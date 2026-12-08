import AmistadCore
import Foundation

/// Las listas de asistentes guardadas en el teléfono, una por evento, para buscar (y, en el 7b, escanear) sin red.
/// Aquí viven sus reglas; el almacén (`RosterStore`) solo guarda, lee y borra.
///
/// **Dueño.** Cada lista lleva la llave de la cuenta que la bajó (`SessionAccount.accountKey`) y solo se entrega a
/// esa cuenta: la de otra no se entrega y se borra. Al terminar la sesión (salir, vencer, entrar otra cuenta) y al
/// arrancar sin sesión se borran todas; un borrado que falla se vuelve a intentar. Al perder el permiso de Entrada
/// en un evento (`keep(only:)`, o la API que contesta `permission_denied`), se borra la de ese evento.
///
/// **Bajar.** La primera vez, completa, por páginas. Mientras baja no se guarda ni se muestra: solo al terminar.
/// Si se corta, lo que llegó se queda en memoria y la siguiente vez sigue desde ahí (misma cuenta, misma sesión,
/// mismos permisos); si no, se descarta. Nunca queda una lista a medias presentada como completa.
///
/// **Actualizar.** Después, solo lo que cambió: `since` es el `serverTime` de la primera página de la bajada
/// anterior. Lo que llega reemplaza; lo cancelado o vencido se quita; aplicar lo mismo dos veces da lo mismo. Si se
/// corta, no se aplica nada y la siguiente vez se pide desde el mismo `since`.
///
/// **Una a la vez por evento.** Si se pide otra mientras una va en camino, al terminar esa se pide una vez más (con
/// lo último que se pidió), y quien la pidió espera a que termine esa última. Las peticiones van en una tarea propia:
/// cancelar la tarea de quien la pidió no deja nada a medias.
///
/// **Sesión.** Lo que se pidió con otra sesión no se guarda ni se entrega. Si cambian mis permisos de Entrada (otra
/// huella, `StaffEvent.checkinScope`), la lista guardada ya no es la que me toca: se baja completa otra vez.
@MainActor
public final class OfflineRosters {
    /// Cómo terminó una sincronización.
    public enum Status: Equatable, Sendable {
        /// Llegó todo lo que faltaba.
        case synced
        /// No hubo conexión: se queda lo guardado.
        case offline
        /// La API contestó con un error: se queda lo guardado.
        case failed(AppError)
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
        var pages = 0
    }

    private let store: any RosterStore
    private let session: any SessionAccount
    private let repository: any RosterRepository
    private let pageSize: Int
    private let now: @Sendable () -> Date
    /// La última sesión que se vio: su generación y si tenía sesión.
    private var seen: (generation: Int, isSignedIn: Bool)
    /// Un borrado no se pudo: se vuelve a intentar.
    private var needsClear = false
    /// Lo último que se le pidió al almacén: cada operación espera a la anterior.
    private var last: Task<Void, Never>?
    /// La sincronización en camino de cada evento.
    private var syncing: [String: Task<Result, Never>] = [:]
    /// Se pidió otra mientras una iba en camino.
    private var again: Set<String> = []
    private var requests: [String: Request] = [:]
    private var partials: [String: Partial] = [:]

    /// - Parameter pageSize: registros por página (la API acepta hasta 100).
    public init(
        store: any RosterStore,
        session: any SessionAccount,
        repository: any RosterRepository,
        pageSize: Int = 100,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.session = session
        self.repository = repository
        self.pageSize = pageSize
        self.now = now
        seen = (session.generation, session.isSignedIn)
    }

    /// Al arrancar la app. Sin sesión, lo guardado era de una sesión que ya terminó: se borra. Si los datos del
    /// teléfono todavía no se pueden leer (antes del primer desbloqueo), no se toca; el dueño decide al leer.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard !session.isSignedIn, protectedDataAvailable else { return }
        await clear()
    }

    /// La sesión cambió (otra generación). Si había sesión, terminó: lo guardado era suyo y se borra.
    public func sessionChanged() async {
        await checkSession()
    }

    /// La lista guardada de un evento, si es de la cuenta con sesión. La de otra cuenta no se entrega y se borra.
    public func saved(eventId: String) async -> StoredRoster? {
        await checkSession()
        let generation = session.generation
        guard session.isSignedIn, let owner = session.accountKey else { return nil }
        let stored = await value { [store] in await store.load(eventId: eventId) }
        guard session.isSignedIn, session.generation == generation, let stored else { return nil }
        guard stored.owner == owner else {
            await run { [store] in _ = await store.remove(eventId: eventId) }
            return nil
        }
        return stored
    }

    /// Mis permisos se volvieron a leer: se borran las listas de los eventos donde ya no tengo Entrada.
    public func keep(only eventIds: Set<String>) async {
        await checkSession()
        for eventId in partials.keys where !eventIds.contains(eventId) {
            partials[eventId] = nil
        }
        let stored = await value { [store] in await store.eventIds() }
        for eventId in stored where !eventIds.contains(eventId) {
            await run { [store] in _ = await store.remove(eventId: eventId) }
        }
    }

    /// Baja o actualiza la lista de un evento. Una a la vez por evento; ver arriba.
    ///
    /// - Parameters:
    ///   - scope: la huella de mis permisos de Entrada en el evento (`StaffEvent.checkinScope`).
    ///   - keys: las llaves que se guardan con la lista.
    public func sync(eventId: String, scope: String, keys: [TicketKey]) async -> Result {
        requests[eventId] = Request(scope: scope, keys: keys)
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

    /// Cuántos registros lleva una bajada completa en camino (o cortada); `nil` si no hay.
    public func downloading(eventId: String) -> Int? {
        partials[eventId].map(\.registrations.count)
    }

    // MARK: - Privado

    private func syncOnce(eventId: String) async -> Result {
        await checkSession()
        guard let request = requests[eventId], session.isSignedIn, let owner = session.accountKey else {
            return Result(roster: nil, status: .sessionChanged)
        }
        let generation = session.generation
        let current = await saved(eventId: eventId)
        guard session.generation == generation else { return Result(roster: nil, status: .sessionChanged) }
        // Con otros permisos, la lista guardada ya no es la que me toca: se baja completa.
        let base = current.flatMap { $0.scope == request.scope ? $0 : nil }
        do {
            let roster: StoredRoster
            if let base {
                roster = try await update(base, eventId: eventId, request: request, generation: generation)
            } else {
                roster = try await download(eventId: eventId, owner: owner, request: request, generation: generation)
            }
            guard session.generation == generation else { return Result(roster: nil, status: .sessionChanged) }
            await run { [store] in _ = await store.save(roster) }
            return Result(roster: roster, status: .synced)
        } catch is SessionChanged {
            return Result(roster: nil, status: .sessionChanged)
        } catch {
            guard session.generation == generation else { return Result(roster: nil, status: .sessionChanged) }
            let appError = AppError(error)
            if appError.code == "permission_denied" {
                partials[eventId] = nil
                await run { [store] in _ = await store.remove(eventId: eventId) }
                return Result(roster: nil, status: .noPermission)
            }
            let kept = current.flatMap { $0.scope == request.scope ? $0 : nil }
            return Result(roster: kept, status: appError.reason == .offline ? .offline : .failed(appError))
        }
    }

    /// La primera bajada: todas las páginas, siguiendo una que se cortó si es de esta cuenta, sesión y permisos.
    private func download(eventId: String, owner: String, request: Request, generation: Int) async throws -> StoredRoster {
        var partial = partials[eventId].flatMap {
            $0.owner == owner && $0.generation == generation && $0.scope == request.scope ? $0 : nil
        } ?? Partial(owner: owner, generation: generation, scope: request.scope)
        partials[eventId] = partial
        while true {
            let page = try await repository.roster(eventId: eventId, first: pageSize, after: partial.cursor, since: nil)
            guard session.generation == generation else {
                partials[eventId] = nil
                throw SessionChanged()
            }
            partial.serverTime = partial.serverTime ?? page.serverTime
            for registration in page.registrations where !registration.isGone {
                partial.registrations[registration.id] = registration
            }
            partial.pages += 1
            partial.cursor = page.endCursor
            partials[eventId] = partial
            // Sin cursor no hay cómo pedir la siguiente: se termina aquí.
            if !page.hasNextPage || page.endCursor == nil { break }
        }
        partials[eventId] = nil
        return StoredRoster(
            eventId: eventId,
            owner: owner,
            scope: request.scope,
            registrations: partial.registrations.values.sorted { $0.id < $1.id },
            since: partial.serverTime ?? now(),
            syncedAt: now(),
            ticketKeys: request.keys
        )
    }

    /// Solo lo que cambió desde la bajada anterior. Se aplica todo junto al final.
    private func update(_ base: StoredRoster, eventId: String, request: Request, generation: Int) async throws -> StoredRoster {
        var changes: [RosterRegistration] = []
        var cursor: String?
        var serverTime: Date?
        while true {
            let page = try await repository.roster(eventId: eventId, first: pageSize, after: cursor, since: base.since)
            guard session.generation == generation else { throw SessionChanged() }
            serverTime = serverTime ?? page.serverTime
            changes += page.registrations
            cursor = page.endCursor
            if !page.hasNextPage || page.endCursor == nil { break }
        }
        return base.applying(changes, since: serverTime ?? base.since, syncedAt: now(), ticketKeys: request.keys)
    }

    private struct SessionChanged: Error {}

    /// Si la generación cambió desde lo último que se vio y había sesión, esa sesión terminó: se borra todo. Sin
    /// sesión, un borrado que había fallado se vuelve a intentar.
    private func checkSession() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        if current.generation != seen.generation {
            let ended = seen.isSignedIn
            seen = current
            partials = [:]
            if ended {
                await clear()
                return
            }
        }
        if needsClear, !current.isSignedIn {
            await clear()
        }
    }

    private func clear() async {
        partials = [:]
        let cleared = await value { [store] in
            var all = true
            for eventId in await store.eventIds() where !(await store.remove(eventId: eventId)) {
                all = false
            }
            return all
        }
        needsClear = !cleared
    }

    private func run(_ operation: @escaping @Sendable () async -> Void) async {
        let previous = last
        let task = Task {
            await previous?.value
            await operation()
        }
        last = task
        await task.value
    }

    private func value<Value: Sendable>(_ operation: @escaping @Sendable () async -> Value) async -> Value {
        let previous = last
        let task = Task {
            await previous?.value
            return await operation()
        }
        last = Task { _ = await task.value }
        return await task.value
    }
}
