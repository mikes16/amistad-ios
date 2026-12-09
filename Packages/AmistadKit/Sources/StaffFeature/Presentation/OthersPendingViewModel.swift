import AmistadCore
import Foundation
import Observation

/// Lo que otra cuenta dejó pendiente en este teléfono (entradas sin subir y cobros sin confirmar): espera a su cuenta,
/// pero no para siempre. Pasados 30 días sin que esa cuenta entre en este teléfono, quien tenga sesión lo puede
/// descartar **a mano**, con una confirmación que dice cuántas entradas y cobros son, de cuándo y que no se van a subir.
/// Nunca se descarta solo.
///
/// Cada cuenta que entra queda anotada con la hora (`AccountPresenceStore`): al arrancar, al cambiar la sesión, al
/// volver al frente y al irse al fondo. Una cuenta que no estaba anotada (lo de antes de esta versión) empieza a contar
/// cuando se ve su pendiente. **La hora no va hacia atrás**: es la de la entrada de Servidores (o la del servidor, si hay
/// una medida reciente: `ServerClock`), y nunca antes de la más tarde que ya se anotó; atrasar el reloj no acerca el
/// plazo ni lo reinicia, y adelantarlo tampoco mientras haya una medida reciente.
@MainActor
@Observable
public final class OthersPendingViewModel {
    /// Cuánto tiene que pasar sin que una cuenta entre para poder descartar lo suyo.
    public static let waiting: TimeInterval = 30 * 24 * 60 * 60

    /// Lo que ya se puede descartar: de qué cuentas y qué es, visto con qué sesión.
    public struct Discardable: Equatable, Sendable {
        public let owners: Set<String>
        public let items: OthersItems
        /// La sesión con que se vio: una confirmación no sirve para otra.
        public let generation: Int
    }

    public private(set) var discardable: Discardable?
    public private(set) var isDiscarding = false

    private let presence: any AccountPresenceStore
    private let scans: ScanQueue
    private let charges: PendingCharges
    private let session: any SessionAccount
    private let now: @MainActor () -> Date
    private let serverClock: ServerClock?

    /// - Parameters:
    ///   - now: la hora que no va hacia atrás (la de la entrada de Servidores).
    ///   - serverClock: con una medida reciente, el plazo cuenta con la hora del servidor (adelantar el reloj del
    ///     teléfono no lo acerca); sin ella, con `now`.
    public init(
        presence: any AccountPresenceStore,
        scans: ScanQueue,
        charges: PendingCharges,
        session: any SessionAccount,
        now: @escaping @MainActor () -> Date,
        serverClock: ServerClock? = nil
    ) {
        self.presence = presence
        self.scans = scans
        self.charges = charges
        self.session = session
        self.now = now
        self.serverClock = serverClock
    }

    /// Anota que la cuenta con sesión está en este teléfono y vuelve a ver qué se puede descartar.
    public func refresh() async {
        let generation = session.generation
        var seen = await presence.load()
        let before = seen
        let time = max(serverClock?.serverNow() ?? now(), seen.values.max() ?? .distantPast)
        let mine = session.isSignedIn ? session.accountKey : nil
        if let mine { seen[mine] = time }
        var others = await scans.othersUnsent()
        for (owner, items) in await charges.othersUnconfirmed() {
            others[owner, default: OthersItems()].add(items)
        }
        for owner in others.keys where seen[owner] == nil {
            // Lo de antes de esta versión: empieza a contar desde que se ve.
            seen[owner] = time
        }
        if seen != before { _ = await presence.save(seen) }
        guard session.generation == generation, mine != nil else {
            discardable = nil
            return
        }
        let old = others.filter { owner, items in
            !items.isEmpty && time.timeIntervalSince(seen[owner] ?? time) >= Self.waiting
        }
        var items = OthersItems()
        for value in old.values { items.add(value) }
        discardable = old.isEmpty ? nil : Discardable(owners: Set(old.keys), items: items, generation: generation)
    }

    /// Descarta lo que se confirmó: con la misma sesión que lo vio, y solo de las cuentas que, revisado de nuevo,
    /// siguen pasadas de plazo.
    public func discard(_ confirmed: Discardable) async {
        guard !isDiscarding, session.isSignedIn, session.generation == confirmed.generation else { return }
        isDiscarding = true
        defer { isDiscarding = false }
        await refresh()
        guard let current = discardable, current.generation == confirmed.generation else { return }
        let owners = current.owners.intersection(confirmed.owners)
        guard !owners.isEmpty else { return }
        _ = await scans.discardOthers(owners)
        _ = await charges.discardOthers(owners)
        var seen = await presence.load()
        for owner in owners { seen[owner] = nil }
        _ = await presence.save(seen)
        await refresh()
    }

    /// El aviso de arriba, con su botón.
    public static let button = "Descartar lo de otra cuenta"
    public static let confirmationTitle = "¿Descartar lo de otra cuenta?"

    /// Lo que dice la confirmación: cuántas entradas y cobros, de cuándo, y que no se van a subir.
    public static func confirmation(_ discardable: Discardable) -> String {
        let items = discardable.items
        var what: [String] = []
        if items.scans > 0 { what.append(items.scans == 1 ? "1 entrada sin subir" : "\(items.scans) entradas sin subir") }
        if items.charges > 0 { what.append(items.charges == 1 ? "1 cobro sin confirmar" : "\(items.charges) cobros sin confirmar") }
        let whose = discardable.owners.count == 1 ? "de otra cuenta que no entra" : "de \(discardable.owners.count) cuentas que no entran"
        var text = "Hay \(what.joined(separator: " y ")) \(whose) en este teléfono desde hace más de 30 días"
        if let first = items.first, let last = items.last {
            let from = Fmt.shortDate(CalendarDay(first))
            let to = Fmt.shortDate(CalendarDay(last))
            text += from == to ? " (del \(from))" : " (del \(from) al \(to))"
        }
        text += ". Si los descartas, se borran de este teléfono y no se van a subir: lo que falte, revísalo en el panel."
        return text
    }
}
