import AmistadCore
import Foundation

/// Los boletos que se abren sin señal. Son de una sola sesión, y aquí viven sus reglas (el almacén, `TicketStore`,
/// solo guarda y lee):
///
/// - Se guardan los boletos activos de eventos que no han terminado, cada vez que la API los da con esta sesión.
///   Lo que se pidió con otra sesión no se guarda.
/// - Solo se muestran con sesión.
/// - Cuando termina la sesión que los guardó (se sale, vence, se borra la cuenta, entra otra cuenta) se borran.
///   La app avisa cada vez que cambia la generación (`sessionChanged()`), y por si el aviso llega tarde, cada
///   lectura y cada guardado revisan antes si cambió: lo de otra cuenta nunca se muestra.
/// - Entrar después de no tener sesión no borra: es la misma cuenta que se abre al volver al frente (el llavero no
///   se lee antes del primer desbloqueo), o una cuenta nueva sobre un almacén que ya se borró al salir.
/// - Al arrancar sin sesión, lo guardado era de una sesión que ya no está: se borra (salvo que los datos del
///   teléfono todavía no se puedan leer; ver `launched(protectedDataAvailable:)`).
///
/// Lo que se le pide al almacén va en orden: un guardado que salió antes de un borrado no puede quedar después.
@MainActor
public final class OfflineTickets {
    private let store: any TicketStore
    private let session: any SessionStatus
    /// La última sesión que se vio: su generación y si tenía sesión.
    private var seen: (generation: Int, isSignedIn: Bool)
    /// Lo último que se le pidió al almacén: cada operación espera a la anterior.
    private var last: Task<Void, Never>?

    public init(store: any TicketStore, session: any SessionStatus) {
        self.store = store
        self.session = session
        seen = (session.generation, session.isSignedIn)
    }

    /// Al arrancar la app. Sin sesión, lo guardado era de una sesión que ya terminó: se borra. Si los datos del
    /// teléfono todavía no se pueden leer (la app arrancó antes del primer desbloqueo), no se toca: el llavero
    /// tampoco se pudo leer y la sesión puede abrirse al volver al frente.
    public func launched(protectedDataAvailable: Bool) async {
        seen = (session.generation, session.isSignedIn)
        guard !session.isSignedIn, protectedDataAvailable else { return }
        await run { [store] in await store.clear() }
    }

    /// La sesión cambió (otra generación). Si había sesión, terminó: lo guardado era suyo y se borra.
    public func sessionChanged() async {
        await sync()
    }

    /// Lo guardado, si hay sesión y es de ella.
    public func saved() async -> SavedTickets? {
        await sync()
        let generation = session.generation
        let saved = await value { [store] in await store.load() }
        // Sin sesión no se muestra nada; y lo que se leyó para otra sesión, tampoco.
        guard session.isSignedIn, session.generation == generation else { return nil }
        return saved
    }

    /// Guarda lo que la API acaba de dar, pedido con la sesión `generation`: solo los boletos activos de eventos
    /// que no han terminado.
    public func save(_ tickets: [Ticket], at date: Date, generation: Int) async {
        await sync()
        guard session.isSignedIn, session.generation == generation else { return }
        let kept = tickets.filter { $0.status == .active && !$0.eventEnded(now: date) }
        await run { [store] in await store.save(SavedTickets(tickets: kept, savedAt: date)) }
    }

    /// Un boleto como la API dice que está ahora, pedido con la sesión `generation`: si sigue activo se
    /// reemplaza en lo guardado; si se anuló, deja de estar guardado.
    public func update(_ ticket: Ticket, generation: Int) async {
        await sync()
        guard session.isSignedIn, session.generation == generation else { return }
        await run { [store] in
            guard let saved = await store.load(), saved.tickets.contains(where: { $0.id == ticket.id }) else { return }
            let tickets = saved.tickets.compactMap { $0.id == ticket.id ? (ticket.status == .active ? ticket : nil) : $0 }
            await store.save(SavedTickets(tickets: tickets, savedAt: saved.savedAt))
        }
    }

    // MARK: - Privado

    /// Si la generación cambió desde lo último que se vio y había sesión, esa sesión terminó: se borra.
    private func sync() async {
        let current = (generation: session.generation, isSignedIn: session.isSignedIn)
        guard current.generation != seen.generation else { return }
        let ended = seen.isSignedIn
        seen = current
        if ended {
            await run { [store] in await store.clear() }
        }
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
