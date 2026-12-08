import AmistadCore
import Foundation
import Observation

/// «Seguir viendo»: el avance de cada mensaje en este teléfono (la API no lo guarda). Aquí viven las reglas:
///
/// - Mientras se reproduce se guarda cada pocos segundos (`saveInterval`), y al pausar, terminar o salir (eso lo
///   pide `MessageViewModel`).
/// - Algo apenas empezado (menos de `minimumSeconds`) no entra.
/// - Visto casi completo cuenta como visto: desde `finishedFraction`, o, en un video largo (desde
///   `longVideoSeconds`), a menos de `finishedRemaining` del final. Terminar de reproducirse también cuenta, aunque
///   no se sepa la duración. Visto se queda visto: volver a verlo (también con «Empezar de nuevo») no lo regresa a
///   «Seguir viendo» ni lo desmarca en la serie.
/// - Al abrir un mensaje con avance, retoma donde iba (salvo que ya se haya visto).
/// - Se guardan los más recientes, hasta `limit`; lo viejo se descarta.
/// - Es del teléfono, no de la cuenta, pero lleva de quién es (`SavedWatchProgress.owner`): sin sesión, de «nadie».
///   Al leer, lo de una cuenta que no es la de ahora (o si ahora no hay sesión) no se entrega y se borra; lo de
///   «nadie» con sesión se adopta (es la misma persona que ya estaba viendo). Con sesión pero sin la llave de la
///   cuenta no se sabe de quién sería: no se guarda ni se entrega nada (como los boletos). Además se borra cuando
///   termina una sesión, y con «Borrar lo que vi».
/// - Un mensaje abierto antes de que terminara una sesión ya no escribe (lo de esa sesión se borró). Entrar no
///   cuenta: quien estaba viendo sin sesión y entra sigue guardando.
///
/// Vive en la presentación porque es observable (`version`, con Observation, que el dominio no importa): la repisa
/// y la serie vuelven a leer cuando cambia. Sus reglas no dependen de SwiftUI.
@MainActor
@Observable
public final class WatchHistory {
    static let saveInterval: Double = 10
    static let minimumSeconds: Double = 30
    static let finishedFraction = 0.95
    static let finishedRemaining: Double = 60
    /// Desde aquí vale «a un minuto del final»; en algo más corto, un minuto sería casi todo.
    static let longVideoSeconds: Double = 10 * 60
    static let limit = 50

    @ObservationIgnored private let store: any WatchProgressStore
    @ObservationIgnored private let session: any SessionAccount
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var seen: (generation: Int, isSignedIn: Bool)
    /// La generación de la última sesión que terminó: lo pedido con ella (o antes) ya no se guarda.
    @ObservationIgnored private var endedSession: Int?
    @ObservationIgnored private var entries: [WatchProgress]?
    /// Cambia con cada cambio del historial (guardar, quitar, borrar): quien lo muestra vuelve a leerlo.
    public private(set) var version = 0

    public init(store: any WatchProgressStore, session: any SessionAccount, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.session = session
        self.now = now
        seen = (session.generation, session.isSignedIn)
    }

    /// La sesión de ahora. Un mensaje la toma al abrirse: si después termina una sesión, ya no guarda.
    public var generation: Int { session.generation }

    /// Todo lo guardado, del más reciente al más viejo.
    public func all() async -> [WatchProgress] {
        await sync()
        return await current()
    }

    /// «Seguir viendo»: lo empezado y no terminado, del más reciente al más viejo.
    public func continueWatching() async -> [WatchProgress] {
        await all().filter { !$0.finished }
    }

    /// Dónde retomar un mensaje: el segundo en que iba, si lo empezó y no lo terminó.
    public func resumePoint(for messageId: String) async -> Double? {
        guard let entry = await all().first(where: { $0.messageId == messageId }), !entry.finished else { return nil }
        return entry.seconds
    }

    /// Los mensajes que ya se vieron completos.
    public func finishedIds() async -> Set<String> {
        Set(await all().filter(\.finished).map(\.messageId))
    }

    /// Guarda el avance de un mensaje abierto con la sesión `generation`: no, si desde entonces terminó una sesión.
    /// Algo apenas empezado no entra (y si ya estaba, se queda como estaba); casi completo, o `ended`, cuenta como
    /// visto, y visto se queda visto.
    public func record(messageId: String, seconds: Double, duration: Double?, ended: Bool = false, generation: Int) async {
        await sync()
        if let endedSession, endedSession >= generation { return }
        let others = await current().filter { $0.messageId != messageId }
        let wasFinished = await current().first { $0.messageId == messageId }?.finished == true
        let finished = ended || wasFinished || Self.isFinished(seconds: seconds, duration: duration)
        guard seconds >= Self.minimumSeconds || finished else { return }
        let entry = WatchProgress(messageId: messageId, seconds: seconds, duration: duration, watchedAt: now(), finished: finished)
        await write(Array(([entry] + others).prefix(Self.limit)))
    }

    /// Quita un mensaje (ya no existe en la API).
    public func remove(_ messageId: String) async {
        let entries = await current()
        guard entries.contains(where: { $0.messageId == messageId }) else { return }
        await write(entries.filter { $0.messageId != messageId })
    }

    /// «Borrar lo que vi».
    public func clear() async {
        entries = []
        version += 1
        await store.clear()
    }

    /// La sesión cambió: si había sesión, terminó y se borra.
    public func sessionChanged() async {
        await sync()
    }

    static func isFinished(seconds: Double, duration: Double?) -> Bool {
        guard let duration, duration > 0 else { return false }
        if seconds >= duration * finishedFraction { return true }
        return duration >= longVideoSeconds && duration - seconds <= finishedRemaining
    }

    // MARK: - Privado

    /// De quién es lo que se guarda y se entrega ahora.
    private enum Holder: Equatable {
        /// Sin sesión: de «nadie».
        case nobody
        case account(String)
        /// Con sesión pero sin la llave de la cuenta: no se sabe de quién.
        case unknown
    }

    private var holder: Holder {
        guard session.isSignedIn else { return .nobody }
        return session.accountKey.map(Holder.account) ?? .unknown
    }

    /// Cada entrada y cada salida cambian la generación. Terminó una sesión si había sesión, o si hubo más de un
    /// cambio sin que nadie mirara (una sesión empezó y terminó en medio).
    private func sync() async {
        guard session.generation != seen.generation else { return }
        let previous = seen
        seen = (session.generation, session.isSignedIn)
        if previous.isSignedIn || session.generation - previous.generation > 1 {
            endedSession = session.generation - 1
            await clear()
        }
    }

    private func current() async -> [WatchProgress] {
        // Sin saber de quién es, nada (y nada se borra: puede ser de la cuenta de ahora).
        let holder = holder
        guard holder != .unknown else { return [] }
        if let entries { return entries }
        guard let saved = await store.load() else {
            entries = []
            return []
        }
        // Lo de otra cuenta (o de una cuenta, sin sesión ahora) no se entrega y se borra.
        if let savedOwner = saved.owner, holder != .account(savedOwner) {
            await clear()
            return []
        }
        let loaded = saved.entries.sorted { $0.watchedAt > $1.watchedAt }
        entries = loaded
        return loaded
    }

    private func write(_ updated: [WatchProgress]) async {
        let owner: String?
        switch holder {
        case .nobody: owner = nil
        case .account(let key): owner = key
        case .unknown: return // con sesión y sin llave no se guarda
        }
        entries = updated
        version += 1
        await store.save(SavedWatchProgress(owner: owner, entries: updated))
    }
}
