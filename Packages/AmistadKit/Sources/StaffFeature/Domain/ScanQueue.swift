import AmistadCore
import Foundation

/// Dónde se anota que cambiaron las entradas guardadas (se marcó una, llegó una respuesta, cambió el turno), como
/// `RosterChanges`. La implementación que la presentación observa es `ScanLog`.
@MainActor
public protocol ScanChanges: AnyObject {
    var version: Int { get }
    func record()
}

/// Las entradas marcadas en este teléfono y su subida. Aquí viven sus reglas; el almacén (`ScanStore`) solo guarda.
///
/// **Primero en el teléfono.** Cada entrada se escribe (con su `clientId`, hora, punto, función, día y si fue sin
/// señal) antes de mostrar «pasa» (`record`): si no se pudo escribir, no se da por marcada. Nada de lo marcado se
/// pierde aunque la app se cierre.
///
/// **Dueño.** Un archivo por cuenta y evento, con la llave de la cuenta. Solo esa cuenta ve y sube sus entradas: nunca
/// se suben las de una persona con la sesión de otra. **No sigue las reglas de borrado de la lista**: perder el
/// permiso, la regla de 24 h y los 7 días sin servidor borran listas y permisos guardados, pero no una entrada
/// pendiente. Al terminar la sesión no se borra lo pendiente: se queda para subirse cuando esa misma cuenta vuelva a
/// entrar (si entra otra, no lo ve; solo sabe cuántas hay, para avisar). Lo que ya tiene respuesta sí se borra al
/// terminar la sesión (trae nombres) y, con sesión, a las 24 h de marcado (el historial es del turno).
///
/// **Subir.** Por lotes de hasta 100, en el orden en que se marcaron, uno a la vez por evento. Cada lote lleva su
/// `Idempotency-Key`, que se guarda con él antes de mandarlo: si no hubo respuesta (sin red, tiempo agotado, la API
/// falló), se vuelve a mandar el mismo lote con la misma llave. Con respuesta, cada entrada queda con lo que dijo la
/// API, y lo que dijo se anota en la lista guardada. Si la API rechaza el lote entero (sin permiso, datos que no
/// acepta), sus entradas quedan rechazadas con el motivo, a la vista: nunca se borran en silencio. Reenviar es seguro:
/// el `clientId` hace que la API no guarde nada dos veces.
@MainActor
public final class ScanQueue {
    /// Cómo terminó una subida.
    public enum UploadStatus: Equatable, Sendable {
        /// No quedó nada pendiente.
        case done
        /// No había nada que subir, o no hay sesión.
        case nothing
        /// Sin conexión, o la API no contestó: se vuelve a intentar con la misma llave.
        case offline
        /// La API falló: se vuelve a intentar con la misma llave.
        case failed(AppError)
        /// La sesión terminó: lo pendiente espera a que esa cuenta vuelva a entrar.
        case sessionEnded
    }

    /// Hasta cuántas entradas lleva un lote (lo que acepta la API).
    public static let batchSize = 100
    /// Cuánto se queda en el historial una entrada con respuesta.
    public static let historyLasts: TimeInterval = 24 * 60 * 60

    private let store: any ScanStore
    private let session: any SessionAccount
    private let repository: any CheckinRepository
    private let rosters: OfflineRosters?
    private let changes: any ScanChanges
    private let deviceId: String?
    private let now: @Sendable () -> Date
    private let newKey: @Sendable () -> UUID
    private let queue = InOrder()
    /// Lo leído de cada archivo en esta sesión. Es la verdad: cada cambio se hace aquí y luego se escribe, en orden.
    private var files: [ScanFileKey: StoredScans] = [:]
    /// Cuántas pendientes hay de otras cuentas en el teléfono.
    private var others = 0
    private var seen: (generation: Int, isSignedIn: Bool)
    private var uploading: [ScanFileKey: Task<UploadStatus, Never>] = [:]
    private var again: Set<ScanFileKey> = []

    /// - Parameters:
    ///   - rosters: dónde se anota lo que contesta la API (las listas guardadas).
    ///   - deviceId: este teléfono, como se registró en la API (`installationId`).
    ///   - newKey: la llave de cada lote nuevo; las pruebas la fijan.
    public init(
        store: any ScanStore,
        session: any SessionAccount,
        repository: any CheckinRepository,
        rosters: OfflineRosters?,
        changes: any ScanChanges,
        deviceId: String?,
        now: @escaping @Sendable () -> Date = { Date() },
        newKey: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.store = store
        self.session = session
        self.repository = repository
        self.rosters = rosters
        self.changes = changes
        self.deviceId = deviceId
        self.now = now
        self.newKey = newKey
        seen = (session.generation, session.isSignedIn)
    }

    /// Cambia con cada entrada marcada, cada respuesta y cada cambio de turno.
    public var version: Int { changes.version }

    // MARK: - Sesión

    /// Al arrancar. Sin sesión, lo que ya tiene respuesta era de una sesión que terminó: se borra (lo pendiente se
    /// queda). Antes del primer desbloqueo no se toca.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard protectedDataAvailable else { return }
        await tidy()
    }

    /// La sesión cambió: lo de la sesión que terminó se olvida en memoria y lo que ya tiene respuesta se borra del
    /// teléfono; lo pendiente se queda para su cuenta.
    public func sessionChanged() async {
        await checkSession()
    }

    // MARK: - Leer

    /// Las entradas de la cuenta con sesión en el evento, en el orden en que se marcaron.
    public func scans(eventId: String) async -> [DoorScan] {
        await file(eventId)?.scans ?? []
    }

    /// Las reglas y el turno guardados de la cuenta con sesión en el evento.
    public func setup(eventId: String) async -> (rules: DoorRules?, shift: ScanShift?) {
        let file = await file(eventId)
        return (file?.rules, file?.shift)
    }

    /// Cuántas pendientes tiene la cuenta con sesión en el evento (de lo ya leído).
    public func pendingCount(eventId: String) -> Int {
        guard let owner = session.accountKey else { return 0 }
        return files[ScanFileKey(owner: owner, eventId: eventId)]?.pending.count ?? 0
    }

    /// Cuántas pendientes tiene la cuenta con sesión en todos los eventos (de lo ya leído; `refreshCounts` lee todo).
    public var pendingTotal: Int {
        guard let owner = session.accountKey else { return 0 }
        return files.filter { $0.key.owner == owner }.values.reduce(0) { $0 + $1.pending.count }
    }

    /// Cuántas pendientes hay en el teléfono de otras cuentas (no se suben con esta sesión).
    public var othersPending: Int { others }

    /// Lee todos los archivos para saber cuántas pendientes hay (de esta cuenta y de otras).
    public func refreshCounts() async {
        await checkSession()
        let owner = session.accountKey
        var count = 0
        for key in await queue.value({ [store] in await store.keys() }) {
            if key.owner == owner {
                _ = await file(key)
            } else if let file = await queue.value({ [store] in await store.load(key) }) {
                count += file.pending.count
            }
        }
        others = count
        changes.record()
    }

    /// Lo que este teléfono marcó y cuenta como entrada (pendiente, o registrada por la API), para que la puerta sepa
    /// sin red quién ya entró.
    public func marked(eventId: String) async -> [KnownCheckin] {
        (await file(eventId)?.scans ?? []).flatMap { scan in
            scan.counted.map {
                KnownCheckin(attendeeId: $0.id, target: scan.target, scannedAt: scan.scannedAt, scannedBy: scan.scannedBy, isMine: true)
            }
        }
    }

    // MARK: - Escribir

    /// Guarda las reglas del evento (de `staffAssignments`) para escanear sin red.
    public func save(rules: DoorRules) async {
        _ = await change(rules.eventId) { $0.rules = rules }
    }

    /// Guarda el turno (punto y función); `nil` al terminarlo.
    public func save(shift: ScanShift?, eventId: String) async {
        _ = await change(eventId) { $0.shift = shift }
    }

    /// Escribe una entrada marcada. `true` solo si quedó escrita en el teléfono: entonces se puede decir «pasa».
    public func record(_ scan: DoorScan) async -> Bool {
        await change(scan.eventId) { $0.scans.append(scan) }
    }

    // MARK: - Subir

    /// Sube lo pendiente de la cuenta con sesión en el evento. Una a la vez por evento: si se pide otra mientras una va
    /// en camino, al terminar esa se sube otra vez, y quien la pidió espera a esa última.
    public func upload(eventId: String) async -> UploadStatus {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return .sessionEnded }
        let key = ScanFileKey(owner: owner, eventId: eventId)
        if let running = uploading[key] {
            again.insert(key)
            return await running.value
        }
        let task = Task { () -> UploadStatus in
            var status = UploadStatus.nothing
            repeat {
                again.remove(key)
                let next = await uploadOnce(key)
                // Si la vuelta de más ya no encontró nada, lo que cuenta es que la anterior subió todo.
                status = next == .nothing && status == .done ? .done : next
            } while again.contains(key)
            uploading[key] = nil
            return status
        }
        uploading[key] = task
        return await task.value
    }

    /// Sube lo pendiente de la cuenta con sesión en todos sus eventos (al volver la red, al volver al frente y cada
    /// cierto tiempo).
    public func uploadAll() async {
        await refreshCounts()
        guard let owner = session.accountKey else { return }
        let events = files.filter { $0.key.owner == owner && !$0.value.pending.isEmpty }.map(\.key.eventId).sorted()
        for eventId in events {
            _ = await upload(eventId: eventId)
        }
    }

    // MARK: - Privado

    private func uploadOnce(_ key: ScanFileKey) async -> UploadStatus {
        var progressed = false
        var retriedConflict = false
        while true {
            guard session.isSignedIn, session.accountKey == key.owner else { return .sessionEnded }
            guard let file = await file(key) else { return progressed ? .done : .nothing }
            let pending = file.pending
            guard !pending.isEmpty else { return progressed ? .done : .nothing }
            // El lote que no tuvo respuesta, igual y con su llave; si no hay, uno nuevo, que se guarda antes de salir.
            let batch: PendingBatch
            if let saved = file.batch, saved.scanIds.contains(where: { id in pending.contains { $0.id == id } }) {
                batch = saved
            } else {
                let fresh = PendingBatch(key: newKey(), scanIds: pending.prefix(Self.batchSize).map(\.id))
                batch = fresh
                _ = await change(key) { $0.batch = fresh }
            }
            let scans = batch.scanIds.compactMap { id in pending.first { $0.id == id } }
            do {
                let outcomes = try await repository.submitCheckins(
                    eventId: key.eventId, deviceId: deviceId, scans: scans, idempotencyKey: batch.key
                )
                await apply(outcomes, to: scans, key: key)
                progressed = true
            } catch let rejected as StaffRejected {
                // La API no aceptó los datos del lote y dijo por qué: no se registró. Queda a la vista con su motivo.
                await refuse(scans, key: key, message: rejected.message)
                progressed = true
            } catch {
                let appError = AppError(error)
                switch appError.reason {
                case .offline, .sessionUnverified, .maintenance:
                    return .offline
                case .unauthenticated:
                    return .sessionEnded
                case .updateRequired:
                    return .failed(appError)
                case .failed:
                    switch appError.code {
                    case "permission_denied", "validation_failed", "not_found":
                        // La API contestó que no: el lote no se registró. Queda a la vista con su motivo.
                        await refuse(scans, key: key, message: Self.refusal(appError))
                        progressed = true
                    case "idempotency_conflict" where !retriedConflict:
                        // La llave ya se usó con otro lote: se arma uno nuevo (el `clientId` hace seguro reenviar).
                        retriedConflict = true
                        _ = await change(key) { $0.batch = nil }
                    default:
                        return .failed(appError)
                    }
                }
            }
        }
    }

    /// Lo que contestó la API: cada entrada del lote con sus resultados, y lo registrado (o lo que ya estaba) en la
    /// lista guardada. Una entrada sin resultados (no debería pasar) sigue pendiente y va en el siguiente lote.
    private func apply(_ outcomes: [CheckinOutcome], to scans: [DoorScan], key: ScanFileKey) async {
        let byScan = Dictionary(grouping: outcomes, by: \.clientId)
        _ = await change(key) { file in
            file.batch = nil
            file.scans = file.scans.map { scan in
                guard scan.isPending, let results = byScan[scan.id], !results.isEmpty else { return scan }
                return scan.answered(.answered(results))
            }
        }
        // En la lista guardada (si cambió la sesión, `OfflineRosters` no la anota: la lista es de la sesión).
        guard let rosters else { return }
        var checkins: [RosterCheckin] = []
        var credentials: [RosterCredential] = []
        for scan in scans {
            for outcome in byScan[scan.id] ?? [] {
                guard let attendeeId = outcome.attendeeId, let checkinId = outcome.checkinId else { continue }
                switch outcome.result {
                case .accepted:
                    checkins.append(RosterCheckin(
                        id: checkinId, attendeeId: attendeeId, sessionId: scan.target.sessionId, dayId: scan.target.dayId,
                        point: scan.point, scannedAt: scan.scannedAt, scannedBy: scan.scannedBy
                    ))
                    let person = scan.people.first { $0.id == attendeeId }
                    credentials += (person?.credentials ?? []).map {
                        RosterCredential(attendeeId: attendeeId, kind: $0, deliveredAt: scan.scannedAt)
                    }
                case .duplicate, .reentry:
                    guard let first = outcome.firstScannedAt else { continue }
                    checkins.append(RosterCheckin(
                        id: checkinId, attendeeId: attendeeId, sessionId: scan.target.sessionId, dayId: scan.target.dayId,
                        point: nil, scannedAt: first, scannedBy: outcome.firstScannedBy ?? ""
                    ))
                default:
                    continue
                }
            }
        }
        if !checkins.isEmpty || !credentials.isEmpty {
            await rosters.record(checkins: checkins, credentials: credentials, eventId: key.eventId)
        }
    }

    private func refuse(_ scans: [DoorScan], key: ScanFileKey, message: String) async {
        let ids = Set(scans.map(\.id))
        _ = await change(key) { file in
            file.batch = nil
            file.scans = file.scans.map { ids.contains($0.id) && $0.isPending ? $0.answered(.refused(message)) : $0 }
        }
    }

    /// El motivo de un rechazo, para mostrarlo.
    private static func refusal(_ appError: AppError) -> String {
        switch appError.code {
        case "permission_denied": return "Tu cuenta no tenía permiso de Entrada al subirla."
        case "not_found": return "No encontramos ese evento."
        default: return "La API no aceptó la entrada."
        }
    }

    /// El archivo de la cuenta con sesión en el evento.
    private func file(_ eventId: String) async -> StoredScans? {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        return await file(ScanFileKey(owner: owner, eventId: eventId))
    }

    private func file(_ key: ScanFileKey) async -> StoredScans? {
        if let cached = files[key] { return cached }
        let generation = session.generation
        let loaded = await queue.value { [store] in await store.load(key) }
        // Mientras se leía pudo cambiar (otra lectura, una entrada marcada): gana lo que ya está en memoria.
        if let cached = files[key] { return cached }
        guard session.generation == generation, var loaded else {
            return nil
        }
        loaded.scans = pruned(loaded.scans, keepAnswered: true)
        files[key] = loaded
        return loaded
    }

    /// Cambia el archivo de la cuenta con sesión en el evento (lo crea si no hay) y lo escribe. `true` si quedó
    /// escrito; si no, el cambio se deshace en memoria.
    private func change(_ eventId: String, _ mutate: (inout StoredScans) -> Void) async -> Bool {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return false }
        return await change(ScanFileKey(owner: owner, eventId: eventId), mutate)
    }

    private func change(_ key: ScanFileKey, _ mutate: (inout StoredScans) -> Void) async -> Bool {
        let before = await file(key)
        // Después de leer: mientras tanto pudo llegar otro cambio, que ya está en memoria.
        var current = files[key] ?? before ?? StoredScans(owner: key.owner, eventId: key.eventId)
        let previous = current
        mutate(&current)
        // Una respuesta que llega cuando la sesión de su cuenta ya terminó se anota, pero lo contestado no se queda (trae
        // nombres): como al terminar la sesión.
        current.scans = pruned(current.scans, keepAnswered: session.isSignedIn && session.accountKey == key.owner)
        files[key] = current
        changes.record()
        guard await write(current) else {
            // No quedó escrito: se deshace solo este cambio (otro que llegó mientras tanto se queda).
            if files[key] == current { files[key] = previous }
            changes.record()
            return false
        }
        return true
    }

    private func write(_ file: StoredScans) async -> Bool {
        await queue.value { [store] in await store.save(file) }
    }

    /// Sin lo que ya tiene respuesta hace más de 24 h (o todo lo que tiene respuesta, al terminar la sesión). Lo
    /// pendiente nunca.
    private func pruned(_ scans: [DoorScan], keepAnswered: Bool) -> [DoorScan] {
        let limit = now().addingTimeInterval(-Self.historyLasts)
        return scans.filter { $0.isPending || (keepAnswered && $0.scannedAt > limit) }
    }

    /// Si la sesión cambió, lo de antes se olvida en memoria y se ordena lo guardado.
    private func checkSession() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        guard current.generation != seen.generation else { return }
        seen = current
        files = [:]
        others = 0
        await tidy()
        changes.record()
    }

    /// Lo que no es de la cuenta con sesión: se queda solo lo pendiente (y su lote); un archivo sin nada pendiente se
    /// quita.
    private func tidy() async {
        let owner = session.isSignedIn ? session.accountKey : nil
        let generation = session.generation
        for key in await queue.value({ [store] in await store.keys() }) where key.owner != owner {
            guard let stored = await queue.value({ [store] in await store.load(key) }), session.generation == generation else { continue }
            var trimmed = stored
            trimmed.scans = pruned(stored.scans, keepAnswered: false)
            let kept = trimmed
            if kept.scans.isEmpty {
                _ = await queue.value { [store] in await store.remove(key) }
            } else if kept != stored {
                _ = await queue.value { [store] in await store.save(kept) }
            }
        }
    }
}
