import AmistadCore
import Foundation
import Observation

/// Lo que otra cuenta dejó pendiente en este teléfono (entradas sin subir y cobros sin confirmar): espera a su cuenta,
/// pero no para siempre. Pasados 30 días sin que esa cuenta trabaje en este teléfono, quien tenga sesión lo puede
/// descartar **a mano**, con una confirmación que dice cuántas entradas y cobros son, de cuándo y que no se van a subir.
/// Nunca se descarta solo.
///
/// Cada cuenta queda anotada con su última actividad en este teléfono (`AccountPresenceStore`), y la marca nunca va
/// hacia atrás:
/// - al entrar y mientras tiene sesión (al arrancar, al cambiar la sesión, al volver al frente, al irse al fondo y
///   cuando contesta el servidor), con la hora del servidor;
/// - con cada entrada o cobro que esa cuenta deja guardado, aunque trabaje sin señal: la hora con que se guardó (la del
///   teléfono). El plazo corre desde lo más reciente de las dos. Un reloj adelantado solo alarga el plazo; uno atrasado
///   no lo acorta (se queda la marca de antes).
///
/// Una cuenta que no estaba anotada (lo de antes de esta versión) empieza a contar cuando se ve su pendiente.
/// **Descartar solo con la hora del servidor** (`ServerClock`): «Descartar lo de otra cuenta» solo se ofrece con una
/// hora del servidor medida en esta sesión de la app. Sin ella (al arrancar, antes de que conteste `staffMe`, o sin red)
/// no se anota nada ni se ofrece descartar (lo que ya se ofrecía deja de ofrecerse): el reloj del teléfono puede ir
/// adelantado o atrasado.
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
    private let serverNow: @MainActor () -> Date?

    /// - Parameter serverNow: la hora del servidor medida en esta sesión de la app (`ServerClock.serverNow`); `nil` si
    ///   todavía no hay una reciente.
    public init(
        presence: any AccountPresenceStore,
        scans: ScanQueue,
        charges: PendingCharges,
        session: any SessionAccount,
        serverNow: @escaping @MainActor () -> Date?
    ) {
        self.presence = presence
        self.scans = scans
        self.charges = charges
        self.session = session
        self.serverNow = serverNow
    }

    /// Anota que la cuenta con sesión está en este teléfono y la última actividad de cada cuenta con algo pendiente, y
    /// vuelve a ver qué se puede descartar. Solo con la hora del servidor: sin ella no anota nada y no ofrece descartar.
    public func refresh() async {
        let generation = session.generation
        guard let time = serverNow() else {
            discardable = nil
            return
        }
        var seen = await presence.load()
        let before = seen
        let mine = session.isSignedIn ? session.accountKey : nil
        // Solo avanza: una marca guardada más tarde (de antes de esta versión, con el reloj del teléfono) se queda.
        if let mine { seen[mine] = max(seen[mine] ?? time, time) }
        var others = await scans.othersUnsent()
        for (owner, items) in await charges.othersUnconfirmed() {
            others[owner, default: OthersItems()].add(items)
        }
        for (owner, items) in others {
            // Lo de antes de esta versión: empieza a contar desde que se ve.
            var latest = seen[owner] ?? time
            // Lo que esa cuenta guardó (también sin señal) es actividad: el plazo corre desde lo último.
            if let last = items.last { latest = max(latest, last) }
            seen[owner] = latest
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
