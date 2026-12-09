import AmistadCore
import Foundation

/// Las listas de asistentes guardadas en el teléfono, una por evento, para buscar (y, en el 7b, escanear) sin red.
/// Aquí viven sus reglas; el almacén (`RosterStore`) solo guarda, lee y borra.
///
/// **Dueño.** Cada lista lleva la llave de la cuenta que la bajó (`SessionAccount.accountKey`) y solo se entrega a
/// esa cuenta: la de otra no se entrega y se borra. Al terminar la sesión (salir, vencer, entrar otra cuenta) y al
/// arrancar sin sesión se borran todas. Un borrado que falla deja la lista marcada en el almacén: no se vuelve a
/// entregar (tampoco a la misma cuenta, ni después de reiniciar) y se reintenta en cada operación y al arrancar.
///
/// **Permisos.** Solo se entrega con la misma huella de Entrada con que se bajó (`saved(eventId:scope:)`); la de
/// otra huella se queda sin mostrarse hasta que la siguiente sincronización la reemplace. Cuando el servidor contesta
/// mis permisos, se borran las listas de los eventos donde ya no tengo Entrada (`keep(only:)`); sin respuesta del
/// servidor, solo las de una Entrada vencida hace más de 24 h según el teléfono (`forget(_:)`). Si la API contesta
/// `permission_denied`, se borra la de ese evento. Una sincronización en camino cuando se borra su evento se detiene
/// y no guarda nada.
///
/// **Bajar.** La primera vez, completa, por páginas. Mientras baja no se guarda ni se muestra: solo al terminar.
/// Si se corta, lo que llegó se queda en memoria y la siguiente vez sigue desde ahí (misma cuenta, misma sesión,
/// mismos permisos); si no, se descarta. Una página que dice «hay más» sin cursor es una bajada fallida. Nunca queda
/// una lista a medias presentada como completa.
///
/// **Actualizar.** Después, solo lo que cambió: `since` es el `serverTime` de la primera página de la bajada
/// anterior. Lo que llega reemplaza; lo cancelado o vencido se quita; y **después** sale lo de `removed` (cancelado,
/// vencido o movido fuera de lo que cubro), con su motivo y las huellas de sus boletos guardados para decir en la puerta
/// por qué no pasa (un registro que vuelve en una actualización deja de contarse como salido). Aplicar lo mismo dos veces
/// da lo mismo. Si se corta, no se aplica nada y la siguiente vez se pide desde el mismo `since`.
///
/// **Bajarla completa otra vez.** Si la API dice `fullSyncRequired` (cambió mi Entrada, se guardaron funciones con
/// Entrada por día, salieron demasiados o `since` es muy viejo), de esa respuesta no se aplica nada y `since` no avanza:
/// se baja completa y, al terminar, reemplaza a la guardada, que **sigue sirviendo** mientras tanto (también para
/// escanear sin red). Si la bajada falla, la lista queda pendiente de renovarse (`needsRenewal`) y cada sincronización la
/// vuelve a bajar completa hasta lograrlo. También cuando `staffMe` contesta otros permisos de Entrada que los de la
/// última bajada completa (`permissionsAnswered`). Durante `settleAfterFull` (70 s) después de una bajada completa, un
/// `fullSyncRequired` no la vuelve a bajar (el aviso sigue en `true` durante el margen de 60 s de la API, también después
/// de bajarla): se queda la recién bajada, sin aplicar nada, y `since` no avanza, así que pasado ese tiempo la siguiente
/// actualización vuelve a preguntar. Nada de esto toca la cola de escaneos: la lista guardada y lo escaneado sin subir
/// son cosas distintas.
///
/// **Una a la vez por evento.** Si se pide otra mientras una va en camino, al terminar esa se pide una vez más (con
/// lo último que se pidió), y quien la pidió espera a que termine esa última. Las peticiones van en una tarea propia:
/// cancelar la tarea de quien la pidió no deja nada a medias.
///
/// **Avisa.** Cada vez que cambia lo guardado de un evento (se guardó o se borró), lo anota en `RosterChanges` y
/// cambia `version(of:)`: la pantalla de la lista abierta se pone al día aunque la sincronización la haya pedido otra.
///
/// **Sesión.** Lo que se pidió con otra sesión no se guarda ni se entrega.
@MainActor
public final class OfflineRosters {
    /// Cómo terminó una sincronización.
    public enum Status: Equatable, Sendable {
        /// Llegó todo lo que faltaba y quedó guardado.
        case synced
        /// No hubo conexión: se queda lo guardado.
        case offline
        /// La API contestó con un error: se queda lo guardado.
        case failed(AppError)
        /// Llegó, pero no se pudo guardar en el teléfono (sin espacio): se queda lo que había.
        case notSaved
        /// Ya no tengo Entrada en el evento: lo guardado se borró.
        case noPermission
        /// La sesión cambió mientras tanto: no se guardó nada.
        case sessionChanged
    }

    /// La lista que hay después de sincronizar (la nueva, o la guardada si no se pudo) y cómo terminó.
    public struct Result: Equatable, Sendable {
        public let roster: StoredRoster?
        public let status: Status
    }

    /// Lo que se pidió sincronizar de un evento: con qué permisos y qué llaves guardar.
    private struct Request {
        let scope: String
        let keys: [TicketKey]
    }

    /// Una bajada completa que se cortó: para seguir desde ahí.
    private struct Partial {
        let owner: String
        let generation: Int
        let scope: String
        var serverTime: Date?
        var cursor: String?
        var registrations: [String: RosterRegistration] = [:]
        /// Cuántos registros trae la lista completa, según la API (`totalCount`).
        var total: Int?
        var pages = 0
    }

    /// Una página dijo que hay más, pero no trajo cómo pedirla.
    private struct IncompletePage: Error {}
    private struct SessionChanged: Error {}
    /// Se borró lo del evento mientras llegaba.
    private struct Removed: Error {}
    /// La API pidió bajar la lista completa.
    private struct FullSyncRequired: Error {}

    /// Cuánto se espera, después de una bajada completa, para pedir otra actualización con `since`: los 60 s del margen
    /// de la API y 10 más.
    public static let settleAfterFull: Duration = .seconds(70)

    private let store: any RosterStore
    private let changes: any RosterChanges
    private let session: any SessionAccount
    private let repository: any RosterRepository
    private let pageSize: Int
    private let now: @Sendable () -> Date
    private let queue = InOrder()
    /// La última sesión que se vio: su generación y si tenía sesión.
    private var seen: (generation: Int, isSignedIn: Bool)
    /// Un borrado no se pudo: se vuelve a intentar.
    private var needsRetry = false
    /// La sincronización en camino de cada evento.
    private var syncing: [String: Task<Result, Never>] = [:]
    /// Se pidió otra mientras una iba en camino.
    private var again: Set<String> = []
    private var requests: [String: Request] = [:]
    /// Se pidió bajar la lista completa (aunque haya una guardada) y todavía no se empieza.
    private var fullRequested: Set<String> = []
    /// La lista guardada hay que renovarla completa (lo pidió la API con `fullSyncRequired`, o `staffMe` trajo otros
    /// permisos de Entrada): sigue sirviendo, y cada sincronización la baja completa hasta que una lo logre.
    private var renewing: Set<String> = []
    private var partials: [String: Partial] = [:]
    /// Cuántas veces se borró lo de cada evento: una sincronización que empezó antes de un borrado se detiene.
    private var removals: [String: Int] = [:]
    /// Lo último leído o guardado de cada evento en esta sesión: volver a leerlo no abre el archivo.
    private var cache: [String: StoredRoster] = [:]
    /// Cuándo terminó la última bajada completa de cada evento (reloj que no salta).
    private var fullSyncedAt: [String: ContinuousClock.Instant] = [:]
    /// La huella de mi Entrada en cada evento, de la última respuesta de `staffMe`.
    private var fingerprints: [String: String] = [:]
    private let elapsed: @Sendable () -> ContinuousClock.Instant

    /// - Parameters:
    ///   - changes: dónde se anota cada cambio a lo guardado de un evento (la presentación lo observa).
    ///   - pageSize: registros por página (la API acepta hasta 100).
    public init(
        store: any RosterStore,
        session: any SessionAccount,
        repository: any RosterRepository,
        changes: any RosterChanges,
        pageSize: Int = 100,
        now: @escaping @Sendable () -> Date = { Date() },
        elapsed: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.store = store
        self.changes = changes
        self.session = session
        self.repository = repository
        self.pageSize = pageSize
        self.now = now
        self.elapsed = elapsed
        seen = (session.generation, session.isSignedIn)
    }

    /// Cambia cada vez que se guarda o se borra la lista del evento.
    public func version(of eventId: String) -> Int {
        changes.version(of: eventId)
    }

    /// Al arrancar. Sin sesión, lo guardado era de una sesión que ya terminó: se borra. Con sesión, se vuelven a
    /// intentar los borrados que fallaron antes. Si los datos del teléfono todavía no se pueden leer (antes del
    /// primer desbloqueo), no se toca; el dueño decide al leer.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard protectedDataAvailable else { return }
        if session.isSignedIn {
            await retryRemovals()
        } else {
            await clear()
        }
    }

    /// La sesión cambió (otra generación). Si había sesión, terminó: lo guardado era suyo y se borra.
    public func sessionChanged() async {
        await checkSession()
    }

    /// La lista guardada de un evento, si es de la cuenta con sesión y se bajó con la huella `scope`. La de otra
    /// cuenta no se entrega y se borra; la de otra huella no se entrega (la siguiente sincronización la reemplaza).
    public func saved(eventId: String, scope: String) async -> StoredRoster? {
        await checkSession()
        let generation = session.generation
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        if let cached = cache[eventId] {
            return cached.scope == scope ? cached : nil
        }
        let stored = await queue.value { [store] in await store.load(eventId: eventId) }
        guard session.isSignedIn, session.generation == generation, let stored else { return nil }
        guard stored.owner == owner else {
            await remove(eventId)
            return nil
        }
        cache[eventId] = stored
        return stored.scope == scope ? stored : nil
    }

    /// Un registro de la lista guardada del evento (de la cuenta con sesión), sea cual sea la huella con que se bajó: para
    /// nombrar a quién se le vendió algo (`similarRecentSale`). `nil` si no está.
    public func registration(id: String, eventId: String) async -> RosterRegistration? {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        let generation = session.generation
        let stored: StoredRoster?
        if let cached = cache[eventId] {
            stored = cached
        } else {
            stored = await queue.value { [store] in await store.load(eventId: eventId) }
        }
        guard session.generation == generation, let stored, stored.owner == owner else { return nil }
        return stored.registrations.first { $0.id == id }
    }

    /// El servidor contestó mis permisos: se borran las listas (y las bajadas a medias) de los eventos donde ya no
    /// tengo Entrada.
    public func keep(only eventIds: Set<String>) async {
        await forget(Set(await storedOrStarted()).subtracting(eventIds))
    }

    /// `staffMe` contestó: la huella de mi Entrada en cada evento (`StaffEvent.checkinFingerprint`). Si la lista guardada
    /// de un evento se bajó completa con otra, la siguiente sincronización la baja completa otra vez (una actualización
    /// no trae lo que mis permisos nuevos alcanzan). Una lista guardada sin huella (de antes del 9c) la toma en su
    /// siguiente bajada completa.
    public func permissionsAnswered(_ fingerprints: [String: String]) async {
        self.fingerprints = fingerprints
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return }
        for (eventId, fingerprint) in fingerprints.sorted(by: { $0.key < $1.key }) {
            let stored: StoredRoster?
            if let cached = cache[eventId] {
                stored = cached
            } else {
                stored = await queue.value { [store] in await store.load(eventId: eventId) }
            }
            if let stored, stored.owner == owner, let saved = stored.fingerprint, saved != fingerprint {
                renewing.insert(eventId)
            }
        }
    }

    /// Se borran las listas (y las bajadas a medias) de estos eventos. Sin respuesta del servidor, para los de una
    /// Entrada vencida hace más de 24 h según el teléfono.
    public func forget(_ eventIds: Set<String>) async {
        await checkSession()
        for eventId in eventIds.sorted() {
            await remove(eventId)
        }
    }

    /// Baja o actualiza la lista de un evento. Una a la vez por evento; ver arriba.
    ///
    /// - Parameters:
    ///   - scope: la huella de mis permisos de Entrada en el evento (`StaffEvent.checkinScope`).
    ///   - keys: las llaves que se guardan con la lista.
    ///   - full: bajarla completa aunque haya una guardada (al abrir el turno de escaneo): los cambios con `since` no
    ///     traen un registro que se movió fuera de mi alcance ni un cambio de nombre o celular. Mientras baja, la
    ///     guardada sigue sirviendo; al terminar, la reemplaza.
    public func sync(eventId: String, scope: String, keys: [TicketKey], full: Bool = false) async -> Result {
        requests[eventId] = Request(scope: scope, keys: keys)
        if full { fullRequested.insert(eventId) }
        if let running = syncing[eventId] {
            again.insert(eventId)
            return await running.value
        }
        let task = Task { () -> Result in
            var result: Result
            repeat {
                again.remove(eventId)
                result = await syncOnce(eventId: eventId)
            } while again.contains(eventId)
            // En el mismo turno en que se decide no repetir: quien pida después empieza una nueva.
            syncing[eventId] = nil
            return result
        }
        syncing[eventId] = task
        return await task.value
    }

    /// Lo que la API contestó a las entradas que subió este teléfono (`ScanQueue`): se anota en la lista guardada del
    /// evento, si es de la cuenta con sesión, para que la puerta lo sepa sin red. No cambia `since`: la siguiente
    /// actualización trae la verdad del servidor. Si mientras tanto se borró la lista o cambió la sesión, no se anota.
    public func record(checkins: [RosterCheckin], credentials: [RosterCredential], eventId: String) async {
        await change(eventId) { $0.recording(checkins: checkins, credentials: credentials) }
    }

    /// Un registro que acaba de vender la taquilla, como lo contestó la API: entra a la lista guardada del evento (o
    /// reemplaza al que tenga su id) sin esperar a la siguiente sincronización, para dejar pasar a sus personas de
    /// inmediato. Mismas reglas que `record`: solo en la lista de la cuenta con sesión y si nadie la borró mientras
    /// tanto; no cambia `since`.
    public func insert(_ registration: RosterRegistration, eventId: String) async {
        await change(eventId) { $0.inserting(registration) }
    }

    /// Un pago que acaba de cobrar la taquilla: el registro de la lista guardada queda como lo contestó la API (el
    /// registro entero, si lo trae; si no, su estado y lo que falta), o sale si ya no tiene lugar. Solo un registro que
    /// ya está en la lista: uno que no está (fuera de mi Entrada) no entra por cobrarle. Con `limited` no se toca nada.
    /// Mismas reglas que `record`.
    public func paid(_ payment: PaymentRecorded, eventId: String) async {
        guard !payment.limited else { return }
        if let registration = payment.registration {
            await change(eventId) { $0.replacing(registration) }
        } else {
            await change(eventId) { $0.paying(payment) }
        }
    }

    /// Cambia la lista guardada del evento, si es de la cuenta con sesión; no si se borró o cambió la sesión mientras
    /// tanto.
    private func change(_ eventId: String, _ transform: (StoredRoster) -> StoredRoster) async {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return }
        let generation = session.generation
        let removed = removals[eventId, default: 0]
        let current: StoredRoster?
        if let cached = cache[eventId] {
            current = cached
        } else {
            current = await queue.value { [store] in await store.load(eventId: eventId) }
        }
        guard session.generation == generation, removals[eventId, default: 0] == removed, let current, current.owner == owner else {
            return
        }
        let updated = transform(current)
        guard updated != current, await queue.value({ [store] in await store.save(updated) }) else { return }
        // Un borrado que llegó mientras se escribía va después en la fila: el archivo se quita y la lista no se queda.
        guard session.generation == generation, removals[eventId, default: 0] == removed else { return }
        cache[eventId] = updated
        changed(eventId)
    }

    /// Pone al día la lista guardada del evento con lo que diga el servidor, con los mismos permisos y llaves con que
    /// se pidió (o se guardó) la última vez. Sin lista ni petición anterior, no hace nada (`nil`). Lo usa la fila de
    /// entradas cuando el servidor corrigió la hora de una entrada: el día lo decide él.
    public func update(eventId: String) async -> Result? {
        await checkSession()
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        if let request = requests[eventId] {
            return await sync(eventId: eventId, scope: request.scope, keys: request.keys)
        }
        let generation = session.generation
        let stored: StoredRoster?
        if let cached = cache[eventId] {
            stored = cached
        } else {
            stored = await queue.value { [store] in await store.load(eventId: eventId) }
        }
        guard session.generation == generation, let stored, stored.owner == owner else { return nil }
        return await sync(eventId: eventId, scope: stored.scope, keys: stored.ticketKeys)
    }

    /// La lista guardada del evento está pendiente de renovarse completa (la API o mis permisos lo pidieron y todavía no
    /// se logra): sigue sirviendo mientras tanto.
    public func needsRenewal(eventId: String) -> Bool {
        renewing.contains(eventId)
    }

    /// Cuántos registros lleva una bajada completa en camino (o cortada), y de cuántos (lo dice la API); `nil` si no hay.
    public func downloading(eventId: String) -> RosterDownload? {
        partials[eventId].map { RosterDownload(count: $0.registrations.count, total: $0.total) }
    }

    // MARK: - Privado

    private func syncOnce(eventId: String) async -> Result {
        await checkSession()
        guard let request = requests[eventId], session.isSignedIn, session.accountKey != nil else {
            return Result(roster: nil, status: .sessionChanged)
        }
        let generation = session.generation
        let current = await saved(eventId: eventId, scope: request.scope)
        guard session.generation == generation, let owner = session.accountKey else {
            return Result(roster: nil, status: .sessionChanged)
        }
        // Después de leer: leer puede borrar la lista de otra cuenta, y eso no detiene esta.
        let removed = removals[eventId, default: 0]
        let full = fullRequested.remove(eventId) != nil || renewing.contains(eventId)
        // Se bajó completa (y la nueva reemplaza a la guardada).
        var whole = false
        do {
            let roster: StoredRoster
            if let current, !full {
                do {
                    roster = try await update(current, eventId: eventId, request: request, generation: generation, removed: removed)
                } catch is FullSyncRequired {
                    // Recién bajada completa: el aviso sigue en `true` durante el margen de la API (60 s). La lista
                    // guardada es de hace un momento; no se vuelve a bajar ni se aplica nada.
                    if let last = fullSyncedAt[eventId], elapsed() - last < Self.settleAfterFull {
                        return Result(roster: current, status: .synced)
                    }
                    // Hay que bajarla completa: de esta respuesta no se aplica nada y `since` no avanza. La guardada sigue
                    // sirviendo hasta que la nueva la reemplace; si esta bajada falla, la siguiente sincronización la
                    // vuelve a intentar.
                    renewing.insert(eventId)
                    roster = try await download(eventId: eventId, owner: owner, request: request, generation: generation, removed: removed)
                    whole = true
                }
            } else {
                // Sin lista, con otros permisos o pedida completa: se baja completa.
                roster = try await download(eventId: eventId, owner: owner, request: request, generation: generation, removed: removed)
                whole = true
            }
            guard await queue.value({ [store] in await store.save(roster) }) else {
                return Result(roster: current, status: .notSaved)
            }
            if whole { renewing.remove(eventId) }
            // Un borrado que llegó mientras se escribía: el archivo ya se quitó (va después en la fila); la lista
            // tampoco se queda en memoria.
            guard removals[eventId, default: 0] == removed else { return Result(roster: nil, status: .noPermission) }
            cache[eventId] = roster
            changed(eventId)
            return Result(roster: roster, status: .synced)
        } catch is SessionChanged {
            return Result(roster: nil, status: .sessionChanged)
        } catch is Removed {
            return Result(roster: nil, status: .noPermission)
        } catch {
            guard session.generation == generation else { return Result(roster: nil, status: .sessionChanged) }
            if error is IncompletePage {
                partials[eventId] = nil
                return Result(roster: current, status: .failed(AppError(.failed)))
            }
            let appError = AppError(error)
            if appError.code == "permission_denied" {
                await remove(eventId)
                return Result(roster: nil, status: .noPermission)
            }
            return Result(roster: current, status: appError.reason == .offline ? .offline : .failed(appError))
        }
    }

    /// Después de cada página: sigue siendo de esta sesión y nadie borró lo del evento.
    private func check(_ eventId: String, generation: Int, removed: Int) throws {
        guard session.generation == generation else {
            partials[eventId] = nil
            throw SessionChanged()
        }
        guard removals[eventId, default: 0] == removed else { throw Removed() }
    }

    /// La primera bajada: todas las páginas, siguiendo una que se cortó si es de esta cuenta, sesión y permisos.
    private func download(eventId: String, owner: String, request: Request, generation: Int, removed: Int) async throws -> StoredRoster {
        var partial = partials[eventId].flatMap {
            $0.owner == owner && $0.generation == generation && $0.scope == request.scope ? $0 : nil
        } ?? Partial(owner: owner, generation: generation, scope: request.scope)
        partials[eventId] = partial
        while true {
            let page = try await repository.roster(eventId: eventId, first: pageSize, after: partial.cursor, since: nil)
            try check(eventId, generation: generation, removed: removed)
            if page.hasNextPage, page.endCursor == nil { throw IncompletePage() }
            partial.serverTime = partial.serverTime ?? page.serverTime
            partial.total = page.totalCount ?? partial.total
            for registration in page.registrations where !registration.isGone {
                partial.registrations[registration.id] = registration
            }
            partial.pages += 1
            partial.cursor = page.endCursor
            partials[eventId] = partial
            if !page.hasNextPage { break }
        }
        partials[eventId] = nil
        fullSyncedAt[eventId] = elapsed()
        return StoredRoster(
            eventId: eventId,
            owner: owner,
            scope: request.scope,
            registrations: partial.registrations.values.sorted { $0.id < $1.id },
            since: partial.serverTime ?? now(),
            syncedAt: now(),
            ticketKeys: request.keys,
            fingerprint: fingerprints[eventId]
        )
    }

    /// Solo lo que cambió desde la bajada anterior: `nodes` y, después, `removed`. Se aplica todo junto al final. Si la API
    /// pide bajarla completa, no se aplica nada.
    private func update(_ base: StoredRoster, eventId: String, request: Request, generation: Int, removed: Int) async throws -> StoredRoster {
        var changes: [RosterRegistration] = []
        var gone: [RosterRemoval] = []
        var cursor: String?
        var serverTime: Date?
        while true {
            let page = try await repository.roster(eventId: eventId, first: pageSize, after: cursor, since: base.since)
            try check(eventId, generation: generation, removed: removed)
            if page.fullSyncRequired { throw FullSyncRequired() }
            if page.hasNextPage, page.endCursor == nil { throw IncompletePage() }
            serverTime = serverTime ?? page.serverTime
            changes += page.registrations
            gone += page.removed
            cursor = page.endCursor
            if !page.hasNextPage { break }
        }
        return base.applying(changes, removed: gone, since: serverTime ?? base.since, syncedAt: now(), ticketKeys: request.keys)
    }

    /// Los eventos con lista guardada o con una bajada a medias.
    private func storedOrStarted() async -> [String] {
        await checkSession()
        let stored = await queue.value { [store] in await store.eventIds() }
        return Array(Set(stored).union(partials.keys))
    }

    /// Borra lo de un evento (la lista y la bajada a medias) y avisa. Una sincronización en camino se detiene.
    private func remove(_ eventId: String) async {
        removals[eventId, default: 0] += 1
        partials[eventId] = nil
        renewing.remove(eventId)
        cache[eventId] = nil
        if !(await queue.value({ [store] in await store.remove(eventId: eventId) })) { needsRetry = true }
        changed(eventId)
    }

    private func changed(_ eventId: String) {
        changes.record(eventId)
    }

    /// Si la generación cambió desde lo último que se vio y había sesión, esa sesión terminó: se borra todo. Un
    /// borrado que había fallado se vuelve a intentar.
    private func checkSession() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        if current.generation != seen.generation {
            let ended = seen.isSignedIn
            seen = current
            partials = [:]
            cache = [:]
            if ended {
                await clear()
                return
            }
        }
        if needsRetry {
            await retryRemovals()
        }
    }

    private func retryRemovals() async {
        needsRetry = !(await queue.value { [store] in await store.retryRemovals() })
    }

    private func clear() async {
        partials = [:]
        cache = [:]
        let stored = await queue.value { [store] in await store.eventIds() }
        for eventId in stored {
            await remove(eventId)
        }
        await retryRemovals()
    }
}

/// Una bajada completa de la lista en camino: cuántos registros lleva y de cuántos (la API lo dice desde el 9a).
public struct RosterDownload: Hashable, Sendable {
    public let count: Int
    public let total: Int?

    public init(count: Int, total: Int?) {
        self.count = count
        self.total = total
    }
}
