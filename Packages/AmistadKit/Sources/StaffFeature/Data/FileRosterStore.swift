import AmistadCore
import Foundation

/// Las listas de asistentes guardadas en archivos del teléfono, una por evento (`roster-<evento>.json`).
///
/// Cada archivo se escribe como todo lo que abre sin señal (`ProtectedFiles`: de una vez, protegido hasta el primer
/// desbloqueo y fuera de los respaldos de iCloud) y lleva la llave de la cuenta dueña. Las fechas van en milisegundos
/// enteros: lo que se lee es idéntico a lo guardado. Un borrado que no se puede (ni dejando un archivo vacío) queda
/// marcado (`RemovalMarks`): no se vuelve a entregar y se reintenta. Solo guarda, lee y borra: qué se guarda, a quién
/// se entrega y cuándo se borra lo decide `OfflineRosters`. La app le da la carpeta (`Application Support/Rosters`);
/// las pruebas, una temporal.
///
/// Lee y escribe en su propia cola (`FileQueue`), no en el grupo cooperativo: con un disco lento, la E/S síncrona no
/// detiene lo demás. Su estado (`marks`) solo se toca dentro de esa cola.
final class FileRosterStore: RosterStore, @unchecked Sendable {
    private let files: ProtectedFiles
    private let queue = FileQueue(label: "org.somosamistad.staff.rosters")
    private lazy var marks = RemovalMarks(files: files)

    init(files: ProtectedFiles) {
        self.files = files
    }

    /// - Parameters:
    ///   - removeItem: cómo se quita un archivo. Las pruebas lo hacen fallar, como cuando el sistema no deja.
    ///   - writeData: cómo se escribe un archivo. Las pruebas lo hacen fallar (sin espacio).
    convenience init(
        directory: URL,
        removeItem: @escaping ProtectedFiles.Remove = { try FileManager.default.removeItem(at: $0) },
        writeData: @escaping ProtectedFiles.Write = { data, url, options in try data.write(to: url, options: options) }
    ) {
        self.init(files: ProtectedFiles(directory: directory, write: writeData, remove: removeItem))
    }

    func load(eventId: String) async -> StoredRoster? {
        await queue.run { self.loadNow(eventId: eventId) }
    }

    func save(_ roster: StoredRoster) async -> Bool {
        await queue.run { self.saveNow(roster) }
    }

    func remove(eventId: String) async -> Bool {
        await queue.run { self.file(for: eventId).map(self.remove) ?? true }
    }

    func eventIds() async -> [String] {
        await queue.run { self.eventIdsNow() }
    }

    func retryRemovals() async -> Bool {
        await queue.run {
            for name in self.marks.names.sorted() {
                _ = self.remove(self.files.url(name))
            }
            return self.marks.names.isEmpty
        }
    }

    // MARK: - En la cola

    private func loadNow(eventId: String) -> StoredRoster? {
        guard let file = file(for: eventId), !marks.contains(file.lastPathComponent), let data = files.read(file) else {
            return nil
        }
        if let stored = try? JSONDecoder().decode(StoredRosterDTO.self, from: data),
           stored.version == StoredRosterDTO.currentVersion,
           let roster = stored.toDomain(),
           roster.eventId == eventId {
            return roster
        }
        // De otra versión, sin dueño, cortado o que no se entiende: no se entrega y se quita.
        _ = remove(file)
        return nil
    }

    private func saveNow(_ roster: StoredRoster) -> Bool {
        guard let file = file(for: roster.eventId) else { return false }
        do {
            try files.write(JSONEncoder().encode(StoredRosterDTO(roster)), to: file)
            // Lo de antes ya no está: si estaba marcado para borrar, ya no hace falta.
            marks.unmark(file.lastPathComponent)
            return true
        } catch {
            // Sin espacio o sin permiso: la anterior se queda (la escritura es atómica); la siguiente sincronización
            // lo vuelve a intentar.
            return false
        }
    }

    private func eventIdsNow() -> [String] {
        let names = Set((try? FileManager.default.contentsOfDirectory(atPath: files.directory.path)) ?? []).union(marks.names)
        return names.compactMap { name in
            guard name.hasPrefix(Self.prefix), name.hasSuffix(Self.suffix) else { return nil }
            return String(name.dropFirst(Self.prefix.count).dropLast(Self.suffix.count))
        }.sorted()
    }

    // MARK: - Privado

    private static let prefix = "roster-"
    private static let suffix = ".json"
    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    /// El archivo de un evento. `nil` si el id no es un nombre de archivo seguro (los de la API son UUID).
    private func file(for eventId: String) -> URL? {
        guard !eventId.isEmpty, eventId.unicodeScalars.allSatisfy({ Self.allowed.contains($0) }) else { return nil }
        return files.url(Self.prefix + eventId + Self.suffix)
    }

    /// Quita el archivo; si no se puede, deja uno sin dueño que nadie lee; si tampoco, lo marca.
    private func remove(_ file: URL) -> Bool {
        if files.remove(file, leaving: Data("{}".utf8)) {
            marks.unmark(file.lastPathComponent)
            return true
        }
        marks.mark(file.lastPathComponent)
        return false
    }
}

/// Lo que se escribe en el archivo de un evento.
struct StoredRosterDTO: Codable, Sendable {
    /// La 2 guarda las fechas en milisegundos enteros.
    static let currentVersion = 2

    let version: Int
    let eventId: String
    let owner: String
    let scope: String
    let since: Int64
    let syncedAt: Int64
    let ticketKeys: [Key]
    let registrations: [Registration]
    /// Lo que salió de la lista (9c). Falta en los archivos de antes: ninguno.
    let removed: [Removal]?
    /// La huella de mi Entrada con que se bajó completa (9c). Falta en los archivos de antes: `nil`.
    let fingerprint: String?

    struct Removal: Codable, Sendable {
        let registrationId: String
        let reason: String
        let sessionId: String?
        let tickets: [Ticket]
    }

    struct Key: Codable, Sendable {
        let keyId: String
        let algorithm: String
        let publicKey: String
        let pem: String
        let current: Bool
    }

    struct Registration: Codable, Sendable {
        let id: String
        let status: String
        let sessionId: String?
        let contactName: String
        let phoneLast4: String?
        let paymentState: String
        let amountDueCents: Int
        let attendees: [Attendee]
        let tickets: [Ticket]
        let checkins: [Checkin]
        let credentials: [Credential]
        /// Total, pagado y fecha límite (9c). Faltan en los archivos de antes: `nil`.
        let totalCents: Int?
        let paidCents: Int?
        let payBy: Int64?
    }

    struct Attendee: Codable, Sendable {
        let id: String
        let name: String
        let active: Bool
        /// 9c. Falta en los archivos de antes: `nil`.
        let personId: String?
    }

    struct Ticket: Codable, Sendable {
        let id: String
        let kind: String
        let status: String
        let codeHash: String
        let attendeeId: String?
    }

    struct Checkin: Codable, Sendable {
        let id: String
        let attendeeId: String
        let sessionId: String?
        let dayId: String?
        let point: String?
        let scannedAt: Int64
        let scannedBy: String
        /// El modo con que se guardó (9a). Falta en los archivos de antes: `nil`.
        let mode: String?
    }

    struct Credential: Codable, Sendable {
        let attendeeId: String
        let kind: String
        let deliveredAt: Int64
    }

    init(_ roster: StoredRoster) {
        version = Self.currentVersion
        eventId = roster.eventId
        owner = roster.owner
        scope = roster.scope
        since = roster.since.millisecondsSince1970
        syncedAt = roster.syncedAt.millisecondsSince1970
        ticketKeys = roster.ticketKeys.map {
            Key(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, current: $0.isCurrent)
        }
        registrations = roster.registrations.map { registration in
            Registration(
                id: registration.id,
                status: registration.status.rawValue,
                sessionId: registration.sessionId,
                contactName: registration.contactName,
                phoneLast4: registration.phoneLast4,
                paymentState: registration.paymentState.rawValue,
                amountDueCents: registration.amountDueCents,
                attendees: registration.attendees.map { Attendee(id: $0.id, name: $0.name, active: $0.isActive, personId: $0.personId) },
                tickets: registration.tickets.map(Self.ticket),
                checkins: registration.checkins.map {
                    Checkin(
                        id: $0.id, attendeeId: $0.attendeeId, sessionId: $0.sessionId, dayId: $0.dayId, point: $0.point,
                        scannedAt: $0.scannedAt.millisecondsSince1970, scannedBy: $0.scannedBy, mode: $0.mode?.rawValue
                    )
                },
                credentials: registration.credentials.map {
                    Credential(attendeeId: $0.attendeeId, kind: $0.kind.rawValue, deliveredAt: $0.deliveredAt.millisecondsSince1970)
                },
                totalCents: registration.totalCents,
                paidCents: registration.paidCents,
                payBy: registration.payBy?.millisecondsSince1970
            )
        }
        removed = roster.removed.map {
            Removal(registrationId: $0.registrationId, reason: $0.reason.rawValue, sessionId: $0.sessionId, tickets: $0.tickets.map(Self.ticket))
        }
        fingerprint = roster.fingerprint
    }

    private static func ticket(_ ticket: RosterTicket) -> Ticket {
        Ticket(id: ticket.id, kind: ticket.kind.rawValue, status: ticket.status.rawValue, codeHash: ticket.codeHash, attendeeId: ticket.attendeeId)
    }

    private static func ticket(_ ticket: Ticket) -> RosterTicket {
        RosterTicket(
            id: ticket.id,
            kind: TicketKind(apiValue: ticket.kind),
            status: TicketStatus(apiValue: ticket.status),
            codeHash: ticket.codeHash,
            attendeeId: ticket.attendeeId
        )
    }

    /// `nil` si no tiene dueño.
    func toDomain() -> StoredRoster? {
        guard !owner.isEmpty else { return nil }
        return StoredRoster(
            eventId: eventId,
            owner: owner,
            scope: scope,
            registrations: registrations.map { registration in
                RosterRegistration(
                    id: registration.id,
                    status: RegistrationStatus(apiValue: registration.status),
                    sessionId: registration.sessionId,
                    contactName: registration.contactName,
                    phoneLast4: registration.phoneLast4,
                    paymentState: StaffPaymentState(apiValue: registration.paymentState),
                    amountDueCents: registration.amountDueCents,
                    attendees: registration.attendees.map { RosterAttendee(id: $0.id, name: $0.name, isActive: $0.active, personId: $0.personId) },
                    tickets: registration.tickets.map(Self.ticket),
                    checkins: registration.checkins.map {
                        RosterCheckin(
                            id: $0.id,
                            attendeeId: $0.attendeeId,
                            sessionId: $0.sessionId,
                            dayId: $0.dayId,
                            point: $0.point,
                            scannedAt: Date(milliseconds: $0.scannedAt),
                            scannedBy: $0.scannedBy,
                            mode: $0.mode.map(CheckinMode.init(apiValue:))
                        )
                    },
                    credentials: registration.credentials.map {
                        RosterCredential(attendeeId: $0.attendeeId, kind: CredentialKind(apiValue: $0.kind), deliveredAt: Date(milliseconds: $0.deliveredAt))
                    },
                    totalCents: registration.totalCents,
                    paidCents: registration.paidCents,
                    payBy: registration.payBy.map(Date.init(milliseconds:))
                )
            },
            since: Date(milliseconds: since),
            syncedAt: Date(milliseconds: syncedAt),
            ticketKeys: ticketKeys.map {
                TicketKey(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, isCurrent: $0.current)
            },
            removed: (removed ?? []).map {
                RosterRemoval(
                    registrationId: $0.registrationId, reason: RosterRemoval.Reason(apiValue: $0.reason), sessionId: $0.sessionId,
                    tickets: $0.tickets.map(Self.ticket)
                )
            },
            fingerprint: fingerprint
        )
    }
}

extension Date {
    /// La hora guardada en milisegundos enteros, igual a `wholeMilliseconds` de la original.
    init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: Double(milliseconds) / 1000)
    }
}
