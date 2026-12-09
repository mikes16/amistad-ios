import AmistadCore
import Foundation

/// Los boletos que se abren sin señal. Son de una sola cuenta, y aquí viven sus reglas (el almacén, `TicketStore`,
/// solo guarda, lee y borra):
///
/// - Lo guardado lleva la llave de la cuenta que lo guardó (`SessionAccount.accountKey`, estable entre arranques)
///   y **solo se entrega a esa cuenta**: lo que no es de la sesión de ahora no se entrega y se borra. Así, lo de
///   otra cuenta nunca se muestra, aunque un borrado haya fallado o la app se haya cerrado antes de borrar.
/// - Se guardan los boletos activos de eventos que no han terminado, cada vez que la API los da con esta sesión,
///   con el dueño de esa sesión. Lo que se pidió con otra sesión no se guarda.
/// - Además, se borra cuando termina la sesión que los guardó (se sale, vence, se borra la cuenta, entra otra
///   cuenta) y al arrancar sin sesión. Un borrado que falla no queda en silencio: se vuelve a intentar en la
///   siguiente operación mientras no haya sesión (con sesión, la llave decide).
/// - La app avisa cada cambio de generación (`sessionChanged()`); por si el aviso llega tarde, cada lectura y cada
///   guardado revisan antes si cambió.
/// - Entrar después de no tener sesión no borra: si es la misma cuenta, lo guardado es suyo.
///
/// Lo que se le pide al almacén va en orden: un guardado que salió antes de un borrado no puede quedar después.
@MainActor
public final class OfflineTickets {
    private let store: any TicketStore
    private let session: any SessionAccount
    /// La última sesión que se vio: su generación y si tenía sesión.
    private var seen: (generation: Int, isSignedIn: Bool)
    /// Un borrado no se pudo: se vuelve a intentar.
    private var needsClear = false
    /// Lo último que se le pidió al almacén: cada operación espera a la anterior.
    private var last: Task<Void, Never>?
    /// Cuántas veces se pidió cambiar lo guardado: un refresco que salió antes de otro cambio no lo pisa.
    private var changes = 0
    /// El refresco en camino: uno solo a la vez.
    private var refreshing: Task<Void, Never>?
    /// Se pidió otro refresco mientras uno iba en camino: al terminar ese, se pide una vez más.
    private var refreshAgain = false

    public init(store: any TicketStore, session: any SessionAccount) {
        self.store = store
        self.session = session
        seen = (session.generation, session.isSignedIn)
    }

    /// Al arrancar la app. Sin sesión, lo guardado era de una sesión que ya terminó: se borra. Si los datos del
    /// teléfono todavía no se pueden leer (la app arrancó antes del primer desbloqueo), no se toca; la llave de la
    /// cuenta decide al leer.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard !session.isSignedIn, protectedDataAvailable else { return }
        await clear()
    }

    /// La sesión cambió (otra generación). Si había sesión, terminó: lo guardado era suyo y se borra.
    public func sessionChanged() async {
        await sync()
    }

    /// Lo guardado, si hay sesión y es de su cuenta. Lo de otra cuenta no se entrega y se borra.
    public func saved() async -> SavedTickets? {
        await sync()
        let generation = session.generation
        let owner = session.accountKey
        let saved = await value { [store] in await store.load() }
        // Sin sesión no se muestra nada; y lo que se leyó para otra sesión, tampoco.
        guard session.isSignedIn, session.generation == generation, let owner, let saved else { return nil }
        guard saved.owner == owner else {
            await clear()
            return nil
        }
        return saved
    }

    /// Guarda lo que la API acaba de dar, pedido con la sesión `generation`: solo los boletos activos de eventos
    /// que no han terminado, con la cuenta de esa sesión como dueña.
    public func save(_ tickets: [Ticket], at date: Date, generation: Int) async {
        changes += 1
        await sync()
        guard session.isSignedIn, session.generation == generation, let owner = session.accountKey else { return }
        let kept = tickets.filter { $0.status == .active && !$0.eventEnded(now: date) }
        await run { [store] in await store.save(SavedTickets(tickets: kept, savedAt: date, owner: owner)) }
    }

    /// Pide mis boletos a la API y los guarda, sin que nadie abra «Mis boletos». La app lo llama al arrancar y al
    /// volver al frente con sesión, y cada vez que cambian mis registros (un registro confirmado, un pago, una
    /// oferta aceptada, un pase guardado). Sin respuesta, lo guardado se queda como estaba.
    ///
    /// Uno solo a la vez. Si se pide otro mientras uno va en camino, el que va pudo salir antes del cambio que lo
    /// motivó (un pago que se confirmó, un pase que se guardó): al terminar se pide una vez más, y quien lo pidió
    /// espera a que termine ese último. Varios pedidos mientras tanto dan una sola petición más, sin ciclos. Y si
    /// mientras tanto se guardó otra cosa (un pase que llegó, una lista más nueva), la respuesta, más vieja, no la
    /// pisa.
    ///
    /// Las peticiones van en una tarea propia: cancelar la tarea de quien lo pidió (la de la raíz, al cambiar lo que
    /// la pidió) no deja el pendiente sin correr ni dos corriendo.
    public func refresh(from repository: any TicketsRepository, now: @escaping @Sendable () -> Date) async {
        if let refreshing {
            refreshAgain = true
            await refreshing.value
            return
        }
        let task = Task {
            repeat {
                refreshAgain = false
                await refreshOnce(from: repository, now: now)
            } while refreshAgain
            // En el mismo turno en que se decide no repetir: quien pida después empieza uno nuevo.
            refreshing = nil
        }
        refreshing = task
        await task.value
    }

    private func refreshOnce(from repository: any TicketsRepository, now: @Sendable () -> Date) async {
        await sync()
        guard session.isSignedIn else { return }
        let generation = session.generation
        let before = changes
        guard let tickets = try? await repository.tickets(includePast: false), changes == before else { return }
        await save(tickets, at: now(), generation: generation)
    }

    /// Un boleto que acaba de llegar a mi cuenta (un pase guardado de un enlace), pedido con la sesión
    /// `generation`: se agrega a lo guardado por esta cuenta (o lo empieza), si sirve para entrar.
    public func add(_ ticket: Ticket, at date: Date, generation: Int) async {
        changes += 1
        await sync()
        guard session.isSignedIn, session.generation == generation, let owner = session.accountKey,
              ticket.status == .active, !ticket.eventEnded(now: date) else { return }
        await run { [store] in
            let current = await store.load().flatMap { $0.owner == owner ? $0 : nil }
            let others = current?.tickets.filter { $0.id != ticket.id } ?? []
            await store.save(SavedTickets(tickets: others + [ticket], savedAt: current?.savedAt ?? date, owner: owner))
        }
    }

    /// Un boleto como la API dice que está ahora, pedido con la sesión `generation`: si sigue activo se
    /// reemplaza en lo guardado; si se anuló, deja de estar guardado. Solo en lo guardado por esta cuenta.
    public func update(_ ticket: Ticket, generation: Int) async {
        changes += 1
        await sync()
        guard session.isSignedIn, session.generation == generation, let owner = session.accountKey else { return }
        await run { [store] in
            guard let saved = await store.load(), saved.owner == owner,
                  saved.tickets.contains(where: { $0.id == ticket.id }) else { return }
            let tickets = saved.tickets.compactMap { $0.id == ticket.id ? (ticket.status == .active ? ticket : nil) : $0 }
            await store.save(SavedTickets(tickets: tickets, savedAt: saved.savedAt, owner: owner))
        }
    }

    /// Salí de mi familia (con la sesión `generation`): se van conmigo los registros donde la única persona soy yo, y
    /// de los compartidos, que se quedan, dejo de ver los boletos. De lo guardado se quitan ya los boletos con alguien
    /// más (`holders`), sin esperar a que la API conteste la lista: un boleto que sí era mío vuelve con ella. Los
    /// pases que me pasaron por un enlace (`shared`) se quedan.
    public func leftFamily(personId: String, generation: Int) async {
        changes += 1
        await sync()
        guard session.isSignedIn, session.generation == generation, let owner = session.accountKey else { return }
        await run { [store] in
            guard let saved = await store.load(), saved.owner == owner else { return }
            let mine = saved.tickets.filter { ticket in
                ticket.shared || (!ticket.holders.isEmpty && ticket.holders.allSatisfy { $0.personId == personId })
            }
            guard mine.count != saved.tickets.count else { return }
            await store.save(SavedTickets(tickets: mine, savedAt: saved.savedAt, owner: owner))
        }
    }

    // MARK: - Privado

    /// Si la generación cambió desde lo último que se vio y había sesión, esa sesión terminó: se borra. Sin
    /// sesión, un borrado que había fallado se vuelve a intentar.
    private func sync() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        if current.generation != seen.generation {
            let ended = seen.isSignedIn
            seen = current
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
        needsClear = !(await value { [store] in await store.clear() })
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
