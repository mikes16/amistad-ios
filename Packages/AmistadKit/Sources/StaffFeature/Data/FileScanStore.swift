import AmistadCore
import Foundation

/// Las entradas marcadas en este teléfono, en archivos: uno por cuenta y evento (`scans-<evento>-<cuenta>.json`, con
/// la llave de la cuenta en hexadecimal).
///
/// Como los otros tres almacenes: se escribe con `ProtectedFiles` (de una vez, protegido hasta el primer desbloqueo y
/// fuera de los respaldos), lleva la llave de la cuenta dueña y las fechas en milisegundos enteros, y lee y escribe en
/// su propia cola (`FileQueue`). A diferencia de la lista, **un archivo que no se entiende no se borra**: puede traer
/// entradas sin subir. Se aparta (`…json.<hora>.unreadable`), se cuenta (`setAside()`) para avisar, el siguiente
/// guardado empieza uno nuevo y al arrancar se vuelve a intentar leer (`retrySetAside()`): el que ya se entiende se
/// junta con lo que ocupe su lugar (sin repetir entradas) y deja de estar apartado. El que sigue sin entenderse solo
/// sale a mano (`discardSetAside(owner:)`, con confirmación). Qué se guarda, a quién se entrega y cuándo se borra lo
/// decide `ScanQueue`.
final class FileScanStore: ScanStore, @unchecked Sendable {
    private let files: ProtectedFiles
    private let queue = FileQueue(label: "org.somosamistad.staff.scans")

    init(files: ProtectedFiles) {
        self.files = files
    }

    func load(_ key: ScanFileKey) async -> StoredScans? {
        await queue.run { self.loadNow(key) }
    }

    func save(_ scans: StoredScans) async -> Bool {
        await queue.run { self.saveNow(scans) }
    }

    func remove(_ key: ScanFileKey) async -> Bool {
        await queue.run {
            guard let file = self.file(for: key) else { return true }
            return self.files.remove(file, leaving: Data("{}".utf8))
        }
    }

    func keys() async -> [ScanFileKey] {
        await queue.run { self.keysNow() }
    }

    func setAside() async -> [SetAsideScans] {
        await queue.run {
            self.setAsideNow().map { url, key in SetAsideScans(key: key, entries: Self.unsentEntries(in: self.files.read(url))) }
        }
    }

    func retrySetAside() async {
        await queue.run {
            // Leer cada archivo con apartados los junta (ver `loadNow`).
            for key in Set(self.setAsideNow().compactMap(\.1)) {
                _ = self.loadNow(key)
            }
        }
    }

    func discardSetAside(owner: String) async -> Int {
        await queue.run {
            // Primero se intenta juntar cada uno (como al leer): uno que ya se entiende y todavía no se juntó trae
            // entradas legibles, que no se tiran. Solo se borra lo que sigue sin entenderse.
            for key in Set(self.setAsideNow().compactMap(\.1)) where key.owner == owner {
                _ = self.loadNow(key)
            }
            var count = 0
            for (url, key) in self.setAsideNow() where key?.owner == owner {
                let entries = Self.unsentEntries(in: self.files.read(url))
                if (try? FileManager.default.removeItem(at: url)) != nil { count += entries }
            }
            return count
        }
    }

    /// Lo apartado junto con lo que ocupa su lugar: las entradas de los dos (las del apartado primero: se marcaron
    /// antes), cada una una vez; las reglas, el turno y el lote en camino, los del que ocupa su lugar (si no tiene
    /// lote, el del apartado: sus entradas siguen ahí).
    static func merging(_ aside: StoredScans, into current: StoredScans) -> StoredScans {
        let known = Set(current.scans.map(\.id))
        var merged = current
        merged.scans = aside.scans.filter { !known.contains($0.id) } + current.scans
        merged.rules = current.rules ?? aside.rules
        merged.shift = current.shift ?? aside.shift
        if merged.batch == nil, let batch = aside.batch, batch.scanIds.allSatisfy({ id in !known.contains(id) }) {
            merged.batch = batch
        }
        return merged
    }

    // MARK: - En la cola

    /// Lo guardado, con lo apartado de esa cuenta y evento que ya se entiende junto (y ya no apartado). Juntarlo al leer
    /// hace que `ScanQueue`, que lee cada archivo una vez por sesión y desde ahí lo tiene en memoria, nunca tenga una
    /// copia sin lo apartado que después pise lo juntado. (Un apartado no se vuelve legible a media ejecución: lo que
    /// esta versión no entiende, no lo entiende hasta que se actualiza la app.)
    private func loadNow(_ key: ScanFileKey) -> StoredScans? {
        var current = readNow(key)
        for (url, asideKey) in setAsideNow() where asideKey == key {
            guard let data = files.read(url), let aside = decode(data, as: key) else { continue }
            // Su lugar puede estar ocupado (el siguiente guardado empezó uno nuevo): se juntan, sin repetir ninguna
            // entrada (`clientId`).
            let merged = current.map { Self.merging(aside, into: $0) } ?? aside
            guard saveNow(merged) else { continue }
            try? FileManager.default.removeItem(at: url)
            current = merged
        }
        return current
    }

    /// El archivo de esa cuenta y evento. Uno que no se entiende se aparta.
    private func readNow(_ key: ScanFileKey) -> StoredScans? {
        guard let file = file(for: key), let data = files.read(file) else { return nil }
        if let scans = decode(data, as: key) { return scans }
        // Uno vacío es el que deja un borrado que no pudo quitar el archivo: no trae nada.
        if ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?.isEmpty == true { return nil }
        // De otra versión, cortado, con otro dueño adentro o que no se entiende: puede traer entradas sin subir. Se aparta
        // sin borrarlo (con la hora en el nombre: nunca pisa otro apartado).
        let aside = file.appendingPathExtension("\(Date().millisecondsSince1970).unreadable")
        try? FileManager.default.moveItem(at: file, to: aside)
        return nil
    }

    /// Lo guardado, si esta versión lo entiende y es de esa cuenta y ese evento.
    private func decode(_ data: Data, as key: ScanFileKey) -> StoredScans? {
        guard let stored = try? JSONDecoder().decode(StoredScansDTO.self, from: data),
              stored.version == StoredScansDTO.currentVersion,
              let scans = stored.toDomain(),
              scans.owner == key.owner, scans.eventId == key.eventId else { return nil }
        return scans
    }

    /// Los apartados, con la cuenta y el evento que dice su nombre.
    private func setAsideNow() -> [(URL, ScanFileKey?)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: files.directory.path)) ?? []
        return names.filter { $0.hasPrefix(Self.prefix) && $0.hasSuffix(".unreadable") }.sorted().map { name in
            let original = name.components(separatedBy: Self.suffix).first.map { $0 + Self.suffix } ?? name
            return (files.url(name), Self.key(of: original))
        }
    }

    /// Cuántas entradas sin respuesta parece traer un archivo que no se entiende (al menos una: no se sabe).
    static func unsentEntries(in data: Data?) -> Int {
        guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scans = json["scans"] as? [[String: Any]] else { return 1 }
        let unsent = scans.filter { ($0["outcomes"] == nil || $0["outcomes"] is NSNull) }.count
        return max(unsent, 1)
    }

    private func saveNow(_ scans: StoredScans) -> Bool {
        guard let file = file(for: ScanFileKey(owner: scans.owner, eventId: scans.eventId)) else { return false }
        do {
            try files.write(JSONEncoder().encode(StoredScansDTO(scans)), to: file)
            return true
        } catch {
            // Sin espacio o sin permiso: la anterior se queda (la escritura es atómica).
            return false
        }
    }

    private func keysNow() -> [ScanFileKey] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: files.directory.path)) ?? []
        return names.compactMap(Self.key(of:)).sorted { ($0.owner, $0.eventId) < ($1.owner, $1.eventId) }
    }

    /// La cuenta y el evento de un nombre `scans-<evento>-<cuenta en hexadecimal>.json`.
    private static func key(of name: String) -> ScanFileKey? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        let middle = name.dropFirst(prefix.count).dropLast(suffix.count)
        guard let dash = middle.lastIndex(of: "-"), let owner = unhex(String(middle[middle.index(after: dash)...])) else {
            return nil
        }
        let eventId = String(middle[..<dash])
        guard isSafe(eventId) else { return nil }
        return ScanFileKey(owner: owner, eventId: eventId)
    }

    // MARK: - Nombres

    private static let prefix = "scans-"
    private static let suffix = ".json"
    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    private static func isSafe(_ eventId: String) -> Bool {
        !eventId.isEmpty && eventId.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// El archivo de una cuenta en un evento. `nil` si el id del evento no es un nombre seguro (los de la API son UUID)
    /// o no hay cuenta.
    private func file(for key: ScanFileKey) -> URL? {
        guard Self.isSafe(key.eventId), !key.owner.isEmpty else { return nil }
        return files.url(Self.prefix + key.eventId + "-" + Self.hex(key.owner) + Self.suffix)
    }

    /// La llave de la cuenta en hexadecimal: un nombre de archivo seguro, sea cual sea.
    private static func hex(_ text: String) -> String {
        Hex.encode(text: text)
    }

    private static func unhex(_ text: String) -> String? {
        Hex.decodeText(text)
    }
}

/// Lo que se escribe en el archivo de una cuenta en un evento.
struct StoredScansDTO: Codable, Sendable {
    static let currentVersion = 1

    let version: Int
    let owner: String
    let eventId: String
    let rules: SavedRules?
    let shift: SavedShift?
    let scans: [SavedScan]
    let batch: SavedBatch?

    struct SavedRules: Codable, Sendable {
        let startsOn: String
        let endsOn: String
        let checkinMode: String
        let reentryAllowed: Bool
        let credentials: [String]
        let points: [String]
        let days: [SavedDay]
        let sessions: [SavedSession]
    }

    struct SavedDay: Codable, Sendable {
        let id: String
        let date: String
        let startTime: String?
        let endTime: String?
    }

    struct SavedSession: Codable, Sendable {
        let id: String
        let title: String?
        let titleEn: String?
        let startsAt: Int64
        let endsAt: Int64?
        let dayId: String?
        let cancelled: Bool
    }

    struct SavedShift: Codable, Sendable {
        let point: String?
        let sessionId: String?
        let day: String?
    }

    struct SavedScan: Codable, Sendable {
        let id: String
        /// Solo mientras no tiene respuesta (o está retenida): es una credencial.
        let ticketCode: String?
        let byHand: Bool
        let people: [SavedPerson]
        let scannedAt: Int64
        let point: String?
        let sessionId: String?
        let offline: Bool
        let registrationId: String
        let contactName: String
        let targetSessionId: String?
        let targetDayId: String?
        let scannedBy: String
        /// Retenida: por qué (`permission`, `disagreement`, `out_of_scope`, `rejected`, `unrecognized`) y el motivo para
        /// mostrar. Uno que esta versión no conoce se lee como `unrecognized` (retenida: nunca pendiente ni contestada).
        let held: String?
        let heldReason: String?
        /// Retenida por desacuerdo o fuera de alcance: la huella de mi Entrada cuando se retuvo. Falta en los archivos de
        /// antes: `nil`.
        let heldFingerprint: String?
        /// Retenida por permiso que ya se mandó una vez sin Entrada vigente (9a). Falta en los archivos de antes: `nil`.
        let retriedWithoutEntry: Bool?
        /// Los resultados de la API; `nil` mientras no tiene respuesta.
        let outcomes: [SavedOutcome]?
        let answeredAt: Int64?
    }

    struct SavedPerson: Codable, Sendable {
        let id: String
        let name: String
        let credentials: [String]
    }

    struct SavedOutcome: Codable, Sendable {
        let attendeeId: String?
        let result: String
        let checkinId: String?
        let message: String
        let firstScannedAt: Int64?
        let firstScannedBy: String?
        let replacedLaterScan: Bool
        let scannedAtAdjusted: Bool
        /// Dónde quedó la entrada, como lo dijo la API (9a). Falta en los archivos de antes: `nil`.
        let sessionId: String?
        let dayId: String?
    }

    struct SavedBatch: Codable, Sendable {
        let key: String
        let scanIds: [String]
    }

    init(_ stored: StoredScans) {
        version = Self.currentVersion
        owner = stored.owner
        eventId = stored.eventId
        rules = stored.rules.map { rules in
            SavedRules(
                startsOn: rules.startsOn.iso,
                endsOn: rules.endsOn.iso,
                checkinMode: rules.checkinMode.rawValue,
                reentryAllowed: rules.reentryAllowed,
                credentials: rules.credentials.map(\.rawValue),
                points: rules.points,
                days: rules.days.map { SavedDay(id: $0.id, date: $0.date.iso, startTime: $0.startTime, endTime: $0.endTime) },
                sessions: rules.sessions.map {
                    SavedSession(
                        id: $0.id, title: $0.title?.es, titleEn: $0.title?.en, startsAt: $0.startsAt.millisecondsSince1970,
                        endsAt: $0.endsAt?.millisecondsSince1970, dayId: $0.dayId, cancelled: $0.cancelled
                    )
                }
            )
        }
        shift = stored.shift.map { SavedShift(point: $0.point, sessionId: $0.sessionId, day: $0.day?.iso) }
        scans = stored.scans.map { scan in
            var held: (kind: String, reason: String)?
            var outcomes: [SavedOutcome]?
            switch scan.answer {
            case nil: break
            case .held(let kind, let reason): held = (kind.rawValue, reason)
            case .answered(let results):
                outcomes = results.map {
                    SavedOutcome(
                        attendeeId: $0.attendeeId, result: $0.result.rawValue, checkinId: $0.checkinId, message: $0.message,
                        firstScannedAt: $0.firstScannedAt?.millisecondsSince1970, firstScannedBy: $0.firstScannedBy,
                        replacedLaterScan: $0.replacedLaterScan, scannedAtAdjusted: $0.scannedAtAdjusted,
                        sessionId: $0.sessionId, dayId: $0.dayId
                    )
                }
            }
            return SavedScan(
                id: scan.id, ticketCode: scan.ticketCode, byHand: scan.byHand,
                people: scan.people.map { SavedPerson(id: $0.id, name: $0.name, credentials: $0.credentials.map(\.rawValue)) },
                scannedAt: scan.scannedAt.millisecondsSince1970, point: scan.point, sessionId: scan.sessionId,
                offline: scan.offline, registrationId: scan.registrationId,
                contactName: scan.contactName, targetSessionId: scan.target.sessionId, targetDayId: scan.target.dayId,
                scannedBy: scan.scannedBy, held: held?.kind, heldReason: held?.reason, heldFingerprint: scan.heldFingerprint,
                retriedWithoutEntry: scan.retriedWithoutEntry ? true : nil,
                outcomes: outcomes, answeredAt: scan.answeredAt?.millisecondsSince1970
            )
        }
        batch = stored.batch.map { SavedBatch(key: $0.key.uuidString.lowercased(), scanIds: $0.scanIds) }
    }

    /// `nil` si no tiene dueño o algo no se entiende.
    func toDomain() -> StoredScans? {
        guard !owner.isEmpty, !eventId.isEmpty else { return nil }
        var parsedRules: DoorRules?
        if let rules {
            guard let startsOn = CalendarDay(iso: rules.startsOn), let endsOn = CalendarDay(iso: rules.endsOn) else { return nil }
            var days: [StaffDay] = []
            for day in rules.days {
                guard let date = CalendarDay(iso: day.date) else { return nil }
                days.append(StaffDay(id: day.id, date: date, startTime: day.startTime, endTime: day.endTime))
            }
            parsedRules = DoorRules(
                eventId: eventId,
                startsOn: startsOn,
                endsOn: endsOn,
                checkinMode: CheckinMode(apiValue: rules.checkinMode),
                reentryAllowed: rules.reentryAllowed,
                credentials: rules.credentials.map(CredentialKind.init(apiValue:)),
                points: rules.points,
                days: days,
                sessions: rules.sessions.map { session in
                    StaffSession(
                        id: session.id, title: session.title.map { LocalizedText(es: $0, en: session.titleEn) },
                        startsAt: Date(milliseconds: session.startsAt), endsAt: session.endsAt.map(Date.init(milliseconds:)),
                        dayId: session.dayId, cancelled: session.cancelled
                    )
                }
            )
        }
        var parsedBatch: PendingBatch?
        if let batch {
            guard let key = UUID(uuidString: batch.key) else { return nil }
            parsedBatch = PendingBatch(key: key, scanIds: batch.scanIds)
        }
        return StoredScans(
            owner: owner,
            eventId: eventId,
            rules: parsedRules,
            shift: shift.map { ScanShift(point: $0.point, sessionId: $0.sessionId, day: $0.day.flatMap(CalendarDay.init(iso:))) },
            scans: scans.map { scan in
                let answer: ScanAnswer?
                if let held = scan.held {
                    // Un motivo que esta versión no conoce: retenida como no reconocida (nunca pendiente ni contestada).
                    answer = .held(ScanHold(rawValue: held) ?? .unrecognized, scan.heldReason ?? "")
                } else if let outcomes = scan.outcomes {
                    let results = outcomes.map {
                        CheckinOutcome(
                            clientId: scan.id, attendeeId: $0.attendeeId, result: CheckinOutcome.Result(apiValue: $0.result),
                            checkinId: $0.checkinId, message: $0.message,
                            firstScannedAt: $0.firstScannedAt.map(Date.init(milliseconds:)), firstScannedBy: $0.firstScannedBy,
                            replacedLaterScan: $0.replacedLaterScan, scannedAtAdjusted: $0.scannedAtAdjusted,
                            sessionId: $0.sessionId, dayId: $0.dayId
                        )
                    }
                    // La versión anterior daba por contestada una entrada con un resultado que no conocía (`other`, que
                    // era `out_of_scope` o `invalid`): nunca quedó guardada en el servidor. Se lee como retenida, para
                    // que no se pierda; ya sin su código (esa versión lo borró), se vuelve a mandar con sus personas.
                    if let unknown = results.first(where: { $0.result == .other }) {
                        answer = .held(.unrecognized, Sentences.join(unknown.message, CheckinOutcome.earlierVersionMessage))
                    } else if let (kind, message) = CheckinOutcome.hold(for: results) {
                        answer = .held(kind, message)
                    } else {
                        answer = .answered(results)
                    }
                } else {
                    answer = nil
                }
                return DoorScan(
                    id: scan.id, eventId: eventId, ticketCode: scan.ticketCode, byHand: scan.byHand,
                    people: scan.people.map {
                        DoorScan.Person(id: $0.id, name: $0.name, credentials: $0.credentials.map(CredentialKind.init(apiValue:)))
                    },
                    scannedAt: Date(milliseconds: scan.scannedAt), point: scan.point, sessionId: scan.sessionId,
                    offline: scan.offline, registrationId: scan.registrationId,
                    contactName: scan.contactName,
                    target: CheckinTarget(sessionId: scan.targetSessionId, dayId: scan.targetDayId),
                    scannedBy: scan.scannedBy, answer: answer, answeredAt: scan.answeredAt.map(Date.init(milliseconds:)),
                    heldFingerprint: scan.heldFingerprint, retriedWithoutEntry: scan.retriedWithoutEntry ?? false
                )
            },
            batch: parsedBatch
        )
    }
}
