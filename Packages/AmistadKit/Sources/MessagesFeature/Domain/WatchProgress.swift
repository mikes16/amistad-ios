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

/// Lo guardado en el teléfono y de quién es: la llave de la cuenta (`SessionAccount.accountKey`), o `nil` si se
/// guardó sin sesión («nadie»).
public struct SavedWatchProgress: Hashable, Sendable {
    public let owner: String?
    public let entries: [WatchProgress]

    public init(owner: String?, entries: [WatchProgress]) {
        self.owner = owner
        self.entries = entries
    }
}

/// Donde se guarda el avance en el teléfono. Solo guarda, lee y borra: las reglas son de `WatchHistory`.
public protocol WatchProgressStore: Sendable {
    /// Lo guardado; `nil` si no hay nada o no se entiende (otro formato).
    func load() async -> SavedWatchProgress?
    func save(_ saved: SavedWatchProgress) async
    func clear() async
}
