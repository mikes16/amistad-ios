import Foundation

/// El avance de «Seguir viendo» en `UserDefaults` del teléfono, con un formato con versión. Solo guarda, lee y
/// borra: las reglas son de `WatchHistory`. Vive en el paquete para probarlo en Linux; la app le da su
/// `UserDefaults`.
actor DefaultsWatchProgressStore: WatchProgressStore {
    static let key = "messages.watchProgress"

    private struct Stored: Codable {
        static let currentVersion = 1
        let version: Int
        let entries: [Entry]
    }

    /// Un `WatchProgress`, como va en el archivo.
    private struct Entry: Codable {
        let messageId: String
        let seconds: Double
        let duration: Double?
        let watchedAt: Date
        let finished: Bool

        init(_ progress: WatchProgress) {
            messageId = progress.messageId
            seconds = progress.seconds
            duration = progress.duration
            watchedAt = progress.watchedAt
            finished = progress.finished
        }

        var progress: WatchProgress {
            WatchProgress(messageId: messageId, seconds: seconds, duration: duration, watchedAt: watchedAt, finished: finished)
        }
    }

    private nonisolated(unsafe) let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func load() async -> [WatchProgress] {
        guard let data = defaults.data(forKey: Self.key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Stored.currentVersion else { return [] }
        return stored.entries.map(\.progress)
    }

    func save(_ entries: [WatchProgress]) async {
        guard let data = try? JSONEncoder().encode(Stored(version: Stored.currentVersion, entries: entries.map(Entry.init))) else { return }
        defaults.set(data, forKey: Self.key)
    }

    func clear() async {
        defaults.removeObject(forKey: Self.key)
    }
}
