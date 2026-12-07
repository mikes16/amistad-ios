import AmistadCore
import Foundation

/// Hasta dónde se vio un mensaje en este teléfono.
public struct WatchProgress: Hashable, Sendable {
    /// El mensaje (`MessageSummary.ID`).
    public let messageId: String
    /// El segundo en que iba.
    public let seconds: Double
    /// Lo que dura, si se sabe.
    public let duration: Double?
    /// Cuándo se vio por última vez.
    public let watchedAt: Date
    /// Ya se vio casi completo: cuenta como visto y no sale en «Seguir viendo».
    public let finished: Bool

    public init(messageId: String, seconds: Double, duration: Double?, watchedAt: Date, finished: Bool) {
        self.messageId = messageId
        self.seconds = seconds
        self.duration = duration
        self.watchedAt = watchedAt
        self.finished = finished
    }

    /// Cuánto se vio, de 0 a 1; `nil` sin duración.
    public var fraction: Double? {
        guard let duration, duration > 0 else { return nil }
        return min(1, max(0, seconds / duration))
    }
}

/// Donde se guarda el avance en el teléfono. Solo guarda, lee y borra: las reglas son de `WatchHistory`.
public protocol WatchProgressStore: Sendable {
    func load() async -> [WatchProgress]
    func save(_ entries: [WatchProgress]) async
    func clear() async
}

/// «Seguir viendo»: el avance de cada mensaje en este teléfono (la API no lo guarda). Aquí viven las reglas:
///
/// - Mientras se reproduce se guarda cada pocos segundos (`saveInterval`), y al pausar, terminar o salir.
/// - Algo apenas empezado (menos de `minimumSeconds`) no entra.
/// - Visto casi completo (desde `finishedFraction`, o a menos de `finishedRemaining` del final) cuenta como visto:
///   sale de «Seguir viendo» y la serie lo marca como visto.
/// - Al abrir un mensaje con avance, retoma donde iba (salvo que ya se haya visto).
/// - Se guardan los más recientes, hasta `limit`; lo viejo se descarta.
/// - Es del teléfono, no de la cuenta: cuando termina una sesión (salir, vencer, cambiar de cuenta) se borra, para
///   que quien entre después no vea lo que veía otra persona. Entrar sin haber tenido sesión no borra: es la misma
///   persona que ya estaba viendo. Y «Borrar lo que vi» lo borra a mano.
@MainActor
public final class WatchHistory {
    static let saveInterval: Double = 10
    static let minimumSeconds: Double = 30
    static let finishedFraction = 0.95
    static let finishedRemaining: Double = 60
    static let limit = 50

    private let store: any WatchProgressStore
    private let session: any SessionStatus
    private let now: @Sendable () -> Date
    private var seen: (generation: Int, isSignedIn: Bool)
    private var entries: [WatchProgress]?
    /// Cambia con cada cambio del historial: quien lo muestra vuelve a leerlo.
    public private(set) var version = 0

    public init(store: any WatchProgressStore, session: any SessionStatus, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.session = session
        self.now = now
        seen = (session.generation, session.isSignedIn)
    }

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

    /// Guarda el avance de un mensaje. Algo apenas empezado no entra (y si ya estaba, se queda como estaba);
    /// casi completo cuenta como visto.
    public func record(messageId: String, seconds: Double, duration: Double?) async {
        await sync()
        let finished = Self.isFinished(seconds: seconds, duration: duration)
        guard seconds >= Self.minimumSeconds || finished else { return }
        let entry = WatchProgress(messageId: messageId, seconds: seconds, duration: duration, watchedAt: now(), finished: finished)
        let others = await current().filter { $0.messageId != messageId }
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
        return seconds >= duration * finishedFraction || duration - seconds <= finishedRemaining
    }

    // MARK: - Privado

    private func sync() async {
        guard session.generation != seen.generation else { return }
        let ended = seen.isSignedIn
        seen = (session.generation, session.isSignedIn)
        if ended {
            await clear()
        }
    }

    private func current() async -> [WatchProgress] {
        if let entries { return entries }
        let loaded = await store.load().sorted { $0.watchedAt > $1.watchedAt }
        entries = loaded
        return loaded
    }

    private func write(_ updated: [WatchProgress]) async {
        entries = updated
        version += 1
        await store.save(updated)
    }
}
