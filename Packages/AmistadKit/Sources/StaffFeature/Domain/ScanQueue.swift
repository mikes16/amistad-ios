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
/// **Primero en el teléfono.** Cada entrada se escribe (con su `clientId`, hora, punto, función y si fue sin señal)
/// antes de mostrar «pasa» (`record`): si no se pudo escribir, no se da por marcada. Nada de lo marcado se pierde
/// aunque la app se cierre.
///
/// **Dueño.** Un archivo por cuenta y evento, con la llave de la cuenta. Solo esa cuenta ve y sube sus entradas: nunca
/// se suben las de una persona con la sesión de otra (la sesión se vuelve a revisar después de cada espera y justo
/// antes de mandar cada lote). **No sigue las reglas de borrado de la lista**: perder el permiso, la regla de 24 h y
/// los 7 días sin servidor borran listas y permisos guardados, pero no una entrada sin registrar. Al terminar la sesión
/// no se borra lo pendiente ni lo retenido: se queda para subirse cuando esa misma cuenta vuelva a entrar (si entra
/// otra, no lo ve; solo sabe cuántas hay, para avisar). Lo que ya tiene respuesta sí se borra al terminar la sesión
/// (trae nombres) y, con sesión, a las 24 h de la respuesta (el historial es del turno).
///
/// **Subir.** Por lotes de hasta 100, en el orden en que se marcaron, uno a la vez por evento. Cada lote lleva su
/// `Idempotency-Key`, que se guarda con él antes de mandarlo: si no hubo respuesta (sin red, tiempo agotado, la API
/// falló), se vuelve a mandar el mismo lote con la misma llave. Con respuesta, cada entrada queda con lo que dijo la
/// API, y lo que dijo se anota en la lista guardada. Una respuesta sin resultados para el lote no es válida: el lote se
/// queda con su llave y se vuelve a intentar más tarde, cada vez más espaciado. Reenviar es seguro: el `clientId` hace
/// que la API no guarde nada dos veces.
///
/// **Retenidas.** Si la API rechaza un lote por permiso, sus entradas quedan **retenidas**: no se registraron, cuentan
/// como pendientes en todos los avisos, no se borran solas y se vuelven a mandar cuando `staffMe` contesta con Entrada
/// vigente en el evento (`permissionsAnswered`), una vez aunque no la haya (la API acepta un escaneo con el permiso que
/// había a su hora hasta 72 h después de que terminó) o con «Subir ahora». **Ninguna respuesta que la app no conozca da
/// una entrada por contestada** (`CheckinOutcome.hold(for:)`): `wrong_session` (un desacuerdo: el teléfono la dejó
/// pasar) y `out_of_scope` (mi permiso no la cubría a su hora) quedan retenidas y vuelven cuando mi Entrada cambia;
/// `invalid` y un valor desconocido, retenidas hasta «Subir ahora». Si la API rechaza un lote por sus datos, sus
/// entradas se mandan de una en una: la que la API no acepta queda retenida con su motivo (solo vuelve con «Subir
/// ahora») y las demás suben. La única salida sin subir es descartarlas a mano (`discardHeld`).
///
/// **Hora corregida.** Si la API registró una entrada con su propia hora (`scannedAtAdjusted`), lo de aquí no se anota
/// en la lista guardada: se pide la lista al día y se toma lo que diga el servidor.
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
        /// La API falló (o contestó algo que no sirve): se vuelve a intentar con la misma llave.
        case failed(AppError)
        /// La sesión terminó (o cambió): lo pendiente espera a que esa cuenta vuelva a entrar.
        case sessionEnded
    }

    /// Hasta cuántas entradas lleva un lote (lo que acepta la API).
    public static let batchSize = 100
    /// Cuánto se queda en el historial una entrada con respuesta, desde la respuesta.
    public static let historyLasts: TimeInterval = 24 * 60 * 60
    /// Lo que se dice de una entrada retenida por permiso.
    public static let permissionHeld = "Tu permiso de Entrada ya no está vigente (venció, se quitó o no alcanza este evento). Pide a Coordinación que te lo dé y se suben solas."

    /// Tras una respuesta sin resultados, cuánto se espera para volver a intentar ese lote: 1, 2, 4… minutos, hasta 30.
    public static func invalidAnswerWait(after attempts: Int) -> TimeInterval {
        min(60 * pow(2, Double(max(attempts - 1, 0))), 30 * 60)
    }

    private let store: any ScanStore
    private let session: any SessionAccount
    private let repository: any CheckinRepository
    private let rosters: OfflineRosters?
    private let changes: any ScanChanges
    private let deviceId: String?
    private let now: @Sendable () -> Date
    private let elapsed: @Sendable () -> Duration
    private let newKey: @Sendable () -> UUID
    private let queue = InOrder()
    /// Lo leído de cada archivo en esta sesión. Es la verdad: cada cambio se hace aquí y luego se escribe, en orden.
    private var files: [ScanFileKey: StoredScans] = [:]
    /// Cuántas sin registrar hay en el teléfono de otras cuentas.
    private var others = 0
    /// Los archivos apartados porque no se entendían: cuántas entradas parecen traer, de esta cuenta y de otras.
    private var setAsideMine = 0
    private var setAsideOthers = 0
    private var seen: (generation: Int, isSignedIn: Bool)
    private var uploading: [ScanFileKey: Task<UploadStatus, Never>] = [:]
    private var again: Set<ScanFileKey> = []
    /// Que la vuelta que sigue vuelva a mandar lo retenido («Subir ahora»).
    private var releasing: Set<ScanFileKey> = []
    /// Entradas que se mandan de una en una (su lote se rechazó por sus datos).
    private var alone: Set<String> = []
    /// Lotes contestados sin resultados: cuántas veces y hasta cuándo no se vuelven a mandar.
    private var invalid: [UUID: (attempts: Int, until: Date)] = [:]

    /// La huella de mi Entrada en un evento ahora (`StaffEvent.checkinFingerprint`), de mis permisos; `nil` si no se
    /// sabe. Se guarda con cada entrada retenida por desacuerdo o fuera de alcance. La pone la app (la cola se arma
    /// antes que la entrada).
    public var checkinFingerprint: @MainActor (String) -> String? = { _ in nil }
    /// La hora del servidor que trajo la respuesta de un lote que salió por primera vez (la de un lote reenviado es la
    /// de su primera respuesta: no sirve para medir el reloj), con lo que tardó desde que salió (medido con un reloj que
    /// no salta) y la hora del teléfono al recibirla.
    public var serverTimeAnswered: @MainActor (_ serverTime: Date, _ took: Duration, _ answeredAt: Date) -> Void = { _, _, _ in }

    /// - Parameters:
    ///   - rosters: dónde se anota lo que contesta la API (las listas guardadas).
    ///   - deviceId: este teléfono, como se registró en la API (`installationId`).
    ///   - elapsed: tiempo transcurrido de un reloj que no cambia con la hora del teléfono (para medir lo que tarda cada
    ///     lote); las pruebas lo controlan.
    ///   - newKey: la llave de cada lote nuevo; las pruebas la fijan.
    public init(
        store: any ScanStore,
        session: any SessionAccount,
        repository: any CheckinRepository,
        rosters: OfflineRosters?,
        changes: any ScanChanges,
        deviceId: String?,
        now: @escaping @Sendable () -> Date = { Date() },
        elapsed: (@Sendable () -> Duration)? = nil,
        newKey: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.store = store
        self.session = session
        self.repository = repository
        self.rosters = rosters
        self.changes = changes
        self.deviceId = deviceId
        self.now = now
        if let elapsed {
            self.elapsed = elapsed
        } else {
            let start = ContinuousClock.now
            self.elapsed = { ContinuousClock.now - start }
        }
        self.newKey = newKey
        seen = (session.generation, session.isSignedIn)
    }

    /// Cambia con cada entrada marcada, cada respuesta y cada cambio de turno.
    public var version: Int { changes.version }

    // MARK: - Sesión

    /// Al arrancar. Vuelve a intentar leer lo apartado (una versión nueva puede entenderlo). Sin sesión, lo que ya tiene
    /// respuesta era de una sesión que terminó: se borra (lo pendiente y lo retenido se quedan). Antes del primer
    /// desbloqueo no se toca.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard protectedDataAvailable else { return }
        await queue.run { [store] in await store.retrySetAside() }
        await tidy()
    }

    /// La sesión cambió: lo de la sesión que terminó se olvida en memoria y lo que ya tiene respuesta se borra del
    /// teléfono; lo pendiente y lo retenido se quedan para su cuenta.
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

    /// Cuántas no ha registrado la API (pendientes o retenidas) de la cuenta con sesión en el evento (de lo ya leído).
    public func pendingCount(eventId: String) -> Int {
        guard let owner = session.accountKey else { return 0 }
        return files[ScanFileKey(owner: owner, eventId: eventId)]?.unsent.count ?? 0
    }

    /// Cuántas retenidas tiene la cuenta con sesión en el evento.
    public func heldCount(eventId: String) -> Int {
        guard let owner = session.accountKey else { return 0 }
        return files[ScanFileKey(owner: owner, eventId: eventId)]?.scans.filter(\.isHeld).count ?? 0
    }

    /// Cuántas no ha registrado la API de la cuenta con sesión, en todos los eventos, también las de un archivo
    /// apartado (de lo ya leído; `refreshCounts` lee todo).
    public var pendingTotal: Int {
        guard let owner = session.accountKey else { return 0 }
        return files.filter { $0.key.owner == owner }.values.reduce(0) { $0 + $1.unsent.count } + setAsideMine
    }

    /// Cuántas sin registrar hay en el teléfono de otras cuentas (no se suben con esta sesión).
    public var othersPending: Int { others + setAsideOthers }

    /// Hay entradas en un archivo que esta versión no pudo leer (de esta cuenta o de otra).
    public var hasSetAside: Bool { setAsideMine + setAsideOthers > 0 }

    /// Cuántas entradas parece traer lo apartado de la cuenta con sesión (se puede descartar a mano).
    public var setAsideCount: Int { setAsideMine }

    /// Lee todos los archivos para saber cuántas sin registrar hay (de esta cuenta y de otras, y en lo apartado).
    public func refreshCounts() async {
        await checkSession()
        let owner = session.isSignedIn ? session.accountKey : nil
        var count = 0
        for key in await queue.value({ [store] in await store.keys() }) {
            if key.owner == owner {
                _ = await file(key)
            } else if let file = await queue.value({ [store] in await store.load(key) }) {
                count += file.unsent.count
            }
        }
        var mine = 0
        var theirs = 0
        for aside in await queue.value({ [store] in await store.setAside() }) {
            if let key = aside.key, key.owner == owner { mine += aside.entries } else { theirs += aside.entries }
        }
        others = count
        setAsideMine = mine
        setAsideOthers = theirs
        changes.record()
    }

    /// Lo que este teléfono marcó y cuenta como entrada (pendiente, retenida o registrada por la API), para que la
    /// puerta sepa sin red quién ya entró.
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
        await record([scan])
    }

    /// Escribe las entradas de un mismo paso por la puerta (un grupo de más de `DoorScan.peoplePerScan` va en varias),
    /// de una vez: o quedan todas escritas o ninguna.
    public func record(_ scans: [DoorScan]) async -> Bool {
        guard let eventId = scans.first?.eventId, scans.allSatisfy({ $0.eventId == eventId }) else { return false }
        return await change(eventId) { $0.scans += scans }
    }

    /// «Descartar» en el historial, ya confirmado: quita las retenidas del evento sin subirlas. Regresa cuántas.
    public func discardHeld(eventId: String) async -> Int {
        var count = 0
        _ = await change(eventId) { file in
            count = file.scans.filter(\.isHeld).count
            file.scans.removeAll(where: \.isHeld)
        }
        return count
    }

    // MARK: - Subir

    /// Sube lo pendiente de la cuenta con sesión en el evento. Una a la vez por evento: si se pide otra mientras una va
    /// en camino, al terminar esa se sube otra vez, y quien la pidió espera a esa última.
    ///
    /// - Parameter retryingHeld: «Subir ahora»: también lo retenido, y sin esperar tras una respuesta sin resultados.
    public func upload(eventId: String, retryingHeld: Bool = false) async -> UploadStatus {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return .sessionEnded }
        let key = ScanFileKey(owner: owner, eventId: eventId)
        if retryingHeld { releasing.insert(key) }
        if let running = uploading[key] {
            again.insert(key)
            return await running.value
        }
        let task = Task { () -> UploadStatus in
            var status = UploadStatus.nothing
            repeat {
                again.remove(key)
                let force = releasing.remove(key) != nil
                if force { await release(key) }
                let next = await uploadOnce(key, force: force)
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
    /// cierto tiempo). Lo retenido no: no se martilla un rechazo.
    public func uploadAll() async {
        await refreshCounts()
        guard let owner = session.accountKey else { return }
        let events = files.filter { $0.key.owner == owner && !$0.value.pending.isEmpty }.map(\.key.eventId).sorted()
        for eventId in events {
            _ = await upload(eventId: eventId)
        }
    }

    /// `staffMe` contestó: en los eventos donde ahora tengo Entrada vigente se vuelve a mandar, en un lote nuevo, lo
    /// retenido por permiso y lo retenido por un desacuerdo o fuera de alcance, esto solo si mi Entrada cambió desde
    /// que se retuvo (su huella): el mismo permiso daría la misma respuesta. Donde no tengo Entrada vigente, lo retenido
    /// por permiso se manda **una vez** (`retriedWithoutEntry`): la API acepta un escaneo con el permiso que había a su
    /// hora hasta 72 h después de que terminó. Lo rechazado por sus datos y lo que no se entendió no: solo con «Subir
    /// ahora».
    public func permissionsAnswered(_ profile: StaffProfile, at date: Date) async {
        await refreshCounts()
        guard session.isSignedIn, let owner = session.accountKey else { return }
        var retries: [(key: ScanFileKey, which: (DoorScan) -> Bool, withoutEntry: Bool)] = []
        for (key, file) in files where key.owner == owner {
            if let event = profile.event(key.eventId), event.canCheckIn(at: date) {
                let fingerprint = event.checkinFingerprint(at: date)
                let which: (DoorScan) -> Bool = { Self.isRetried($0, fingerprint: fingerprint) }
                if file.scans.contains(where: which) { retries.append((key, which, false)) }
            } else if file.scans.contains(where: Self.isRetriedWithoutEntry) {
                retries.append((key, Self.isRetriedWithoutEntry, true))
            }
        }
        for retry in retries.sorted(by: { $0.key.eventId < $1.key.eventId }) {
            await release(retry.key, withoutEntry: retry.withoutEntry, retry.which)
            _ = await upload(eventId: retry.key.eventId)
        }
    }

    /// Lo que la API no ha registrado de cada otra cuenta en este teléfono: cuántas y de cuándo (lo apartado de otra
    /// cuenta cuenta con su dueño, sin fecha). La de la sesión no está.
    public func othersUnsent() async -> [String: OthersItems] {
        await checkSession()
        let mine = session.isSignedIn ? session.accountKey : nil
        var result: [String: OthersItems] = [:]
        for key in await queue.value({ [store] in await store.keys() }) where key.owner != mine {
            guard let file = await queue.value({ [store] in await store.load(key) }) else { continue }
            let unsent = file.unsent
            guard !unsent.isEmpty else { continue }
            result[key.owner, default: OthersItems()].add(scans: unsent.count, dates: unsent.map(\.scannedAt))
        }
        for aside in await queue.value({ [store] in await store.setAside() }) {
            guard let owner = aside.key?.owner, owner != mine else { continue }
            result[owner, default: OthersItems()].add(scans: aside.entries, dates: [])
        }
        return result
    }

    /// Borra lo de esas otras cuentas (nunca lo de la sesión), ya confirmado a mano por quien tiene sesión. Sin sesión
    /// no borra nada. Regresa cuántas entradas eran.
    public func discardOthers(_ owners: Set<String>) async -> Int {
        await checkSession()
        guard session.isSignedIn, let mine = session.accountKey else { return 0 }
        let owners = owners.filter { $0 != mine }
        var count = 0
        for key in await queue.value({ [store] in await store.keys() }) where owners.contains(key.owner) {
            count += await queue.value({ [store] in await store.load(key) })?.unsent.count ?? 0
            _ = await queue.value { [store] in await store.remove(key) }
        }
        for owner in owners.sorted() {
            count += await queue.value { [store] in await store.discardSetAside(owner: owner) }
        }
        await refreshCounts()
        return count
    }

    /// «Descartar» lo apartado de la cuenta con sesión, ya confirmado. Regresa cuántas entradas parecía traer.
    public func discardSetAside() async -> Int {
        guard session.isSignedIn, let owner = session.accountKey else { return 0 }
        let count = await queue.value { [store] in await store.discardSetAside(owner: owner) }
        await refreshCounts()
        return count
    }

    // MARK: - Privado

    /// Lo que se suelta cuando `staffMe` contesta con Entrada vigente: lo retenido por permiso, y por desacuerdo si mi
    /// Entrada cambió desde que se retuvo.
    private static func isRetried(_ scan: DoorScan, fingerprint: String) -> Bool {
        switch scan.answer {
        case .held(.permission, _)?: true
        case .held(.disagreement, _)?, .held(.outOfScope, _)?: scan.heldFingerprint != fingerprint
        default: false
        }
    }

    /// Lo que se manda una vez sin Entrada vigente: lo retenido por permiso que todavía no se mandó así.
    private static func isRetriedWithoutEntry(_ scan: DoorScan) -> Bool {
        if case .held(.permission, _)? = scan.answer { return !scan.retriedWithoutEntry }
        return false
    }

    /// Lo retenido que cumple `which` (o todo) vuelve a estar pendiente.
    private func release(_ key: ScanFileKey, withoutEntry: Bool = false, _ which: ((DoorScan) -> Bool)? = nil) async {
        guard isOwner(key), files[key]?.scans.contains(where: \.isHeld) ?? true else { return }
        _ = await change(key) { file in
            file.scans = file.scans.map { scan in
                guard scan.isHeld, which?(scan) ?? true else { return scan }
                return scan.released(withoutEntry: withoutEntry)
            }
        }
    }

    /// La sesión sigue siendo de la cuenta del archivo.
    private func isOwner(_ key: ScanFileKey) -> Bool {
        session.isSignedIn && session.accountKey == key.owner
    }

    private func uploadOnce(_ key: ScanFileKey, force: Bool) async -> UploadStatus {
        var progressed = false
        var retriedConflict = false
        while true {
            guard isOwner(key) else { return .sessionEnded }
            let file = await file(key)
            // Leer pudo tardar: la cuenta pudo cambiar.
            guard isOwner(key) else { return .sessionEnded }
            guard let pending = file?.pending, !pending.isEmpty else { return progressed ? .done : .nothing }
            // El lote que no tuvo respuesta, igual y con su llave; si no hay, uno nuevo, que se guarda antes de salir.
            // Una entrada cuyo lote se rechazó por sus datos va sola.
            let batch: PendingBatch
            var isFresh = false
            if let saved = file?.batch, saved.scanIds.contains(where: { id in pending.contains { $0.id == id } }) {
                batch = saved
            } else {
                isFresh = true
                let ids = alone.contains(pending[0].id)
                    ? [pending[0].id]
                    : pending.filter { !alone.contains($0.id) }.prefix(Self.batchSize).map(\.id)
                let fresh = PendingBatch(key: newKey(), scanIds: ids)
                batch = fresh
                _ = await change(key) { $0.batch = fresh }
            }
            if let wait = invalid[batch.key], !force, now() < wait.until {
                return .failed(AppError(.failed, code: "invalid_answer"))
            }
            let scans = batch.scanIds.compactMap { id in pending.first { $0.id == id } }
            // Justo antes de mandar: escribir la llave pudo tardar, y mientras tanto pudo cambiar la cuenta.
            guard isOwner(key) else { return .sessionEnded }
            do {
                let sentAt = elapsed()
                let answer = try await repository.submitCheckins(
                    eventId: key.eventId, deviceId: deviceId, scans: scans, idempotencyKey: batch.key
                )
                if isFresh, let serverTime = answer.serverTime { serverTimeAnswered(serverTime, elapsed() - sentAt, now()) }
                let outcomes = answer.outcomes
                guard outcomes.contains(where: { outcome in scans.contains { $0.id == outcome.clientId } }) else {
                    // Sin resultados para el lote: no es una respuesta. Se queda con su llave, y se espera más cada vez.
                    let attempts = (invalid[batch.key]?.attempts ?? 0) + 1
                    invalid[batch.key] = (attempts, now().addingTimeInterval(Self.invalidAnswerWait(after: attempts)))
                    return .failed(AppError(.failed, code: "invalid_answer"))
                }
                invalid[batch.key] = nil
                await apply(outcomes, to: scans, key: key)
                progressed = true
            } catch let rejected as StaffRejected {
                // La API no aceptó los datos del lote. Si eran varias, se mandan de una en una: solo la que tiene el
                // problema se queda retenida, con su motivo.
                if scans.count > 1 {
                    alone.formUnion(scans.map(\.id))
                    _ = await change(key) { $0.batch = nil }
                } else {
                    await hold(scans, key: key, .rejected, message: rejected.message)
                }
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
                    case "permission_denied":
                        // El permiso venció o se quitó: no se registró. Queda retenido hasta que vuelva.
                        await hold(scans, key: key, .permission, message: Self.permissionHeld)
                        progressed = true
                    case "not_found":
                        await hold(scans, key: key, .rejected, message: "No encontramos ese evento.")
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

    /// Lo que contestó la API: cada entrada del lote con sus resultados (y ya sin su código), y lo registrado (o lo que
    /// ya estaba) en la lista guardada. Una entrada sin resultados sigue pendiente y va en el siguiente lote.
    private func apply(_ outcomes: [CheckinOutcome], to scans: [DoorScan], key: ScanFileKey) async {
        let byScan = Dictionary(grouping: outcomes, by: \.clientId)
        let date = now()
        let fingerprint = checkinFingerprint(key.eventId)
        _ = await change(key) { file in
            file.batch = nil
            file.scans = file.scans.map { scan in
                guard scan.isPending, let results = byScan[scan.id], !results.isEmpty else { return scan }
                // Un desacuerdo (`wrong_session`), fuera de alcance (`out_of_scope`), datos que no se aceptaron
                // (`invalid`) o algo que esta versión no conoce: no se registró. Queda retenida con lo que dijo la API.
                if let (kind, message) = CheckinOutcome.hold(for: results) {
                    let keepsFingerprint = kind == .disagreement || kind == .outOfScope
                    return scan.answered(.held(kind, message), at: date, fingerprint: keepsFingerprint ? fingerprint : nil)
                }
                return scan.answered(.answered(results), at: date)
            }
        }
        for scan in scans where byScan[scan.id] != nil { alone.remove(scan.id) }
        // En la lista guardada (si cambió la sesión, `OfflineRosters` no la anota: la lista es de la sesión).
        guard let rosters else { return }
        var checkins: [RosterCheckin] = []
        var credentials: [RosterCredential] = []
        var serverDecidesTheDay = false
        for scan in scans where CheckinOutcome.hold(for: byScan[scan.id] ?? []) == nil {
            for outcome in byScan[scan.id] ?? [] {
                guard let attendeeId = outcome.attendeeId, let checkinId = outcome.checkinId else { continue }
                // Con la hora corregida, el día (y la hora) los decidió el servidor: no se anotan los de aquí.
                if outcome.scannedAtAdjusted {
                    serverDecidesTheDay = true
                    continue
                }
                switch outcome.result {
                case .accepted:
                    // Dónde quedó lo dice la API (`sessionId`, `dayId`); antes de que los diera, el lugar de aquí.
                    checkins.append(RosterCheckin(
                        id: checkinId, attendeeId: attendeeId, sessionId: outcome.sessionId ?? scan.target.sessionId,
                        dayId: outcome.dayId ?? scan.target.dayId, point: scan.point, scannedAt: scan.scannedAt,
                        scannedBy: scan.scannedBy
                    ))
                    let person = scan.people.first { $0.id == attendeeId }
                    credentials += (person?.credentials ?? []).map {
                        RosterCredential(attendeeId: attendeeId, kind: $0, deliveredAt: scan.scannedAt)
                    }
                case .duplicate, .reentry:
                    guard let first = outcome.firstScannedAt else { continue }
                    checkins.append(RosterCheckin(
                        id: checkinId, attendeeId: attendeeId, sessionId: outcome.sessionId ?? scan.target.sessionId,
                        dayId: outcome.dayId ?? scan.target.dayId, point: nil, scannedAt: first,
                        scannedBy: outcome.firstScannedBy ?? ""
                    ))
                default:
                    continue
                }
            }
        }
        if !checkins.isEmpty || !credentials.isEmpty {
            await rosters.record(checkins: checkins, credentials: credentials, eventId: key.eventId)
        }
        if serverDecidesTheDay {
            // Se pide la lista al día y se toma lo que diga el servidor.
            _ = await rosters.update(eventId: key.eventId)
        }
    }

    /// La API rechazó estas entradas: quedan retenidas, con su motivo (nunca se borran solas).
    private func hold(_ scans: [DoorScan], key: ScanFileKey, _ kind: ScanHold, message: String) async {
        let ids = Set(scans.map(\.id))
        let date = now()
        _ = await change(key) { file in
            file.batch = nil
            file.scans = file.scans.map { ids.contains($0.id) && $0.isPending ? $0.answered(.held(kind, message), at: date) : $0 }
        }
        alone.subtract(ids)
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
        guard session.generation == generation, var loaded else { return nil }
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
        // nombres): como al terminar la sesión. Lo pendiente y lo retenido, siempre.
        current.scans = pruned(current.scans, keepAnswered: isOwner(key))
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

    /// Sin lo que ya tiene respuesta hace más de 24 h (contadas desde la respuesta), o sin todo lo que tiene respuesta
    /// al terminar la sesión. Lo pendiente y lo retenido nunca.
    private func pruned(_ scans: [DoorScan], keepAnswered: Bool) -> [DoorScan] {
        let limit = now().addingTimeInterval(-Self.historyLasts)
        return scans.filter { $0.isUnsent || (keepAnswered && ($0.answeredAt ?? $0.scannedAt) > limit) }
    }

    /// Si la sesión cambió, lo de antes se olvida en memoria y se ordena lo guardado.
    private func checkSession() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        guard current.generation != seen.generation else { return }
        seen = current
        files = [:]
        others = 0
        setAsideMine = 0
        setAsideOthers = 0
        alone = []
        await tidy()
        changes.record()
    }

    /// Lo que no es de la cuenta con sesión: se queda solo lo pendiente y lo retenido (y su lote); un archivo sin nada
    /// de eso se quita.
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
