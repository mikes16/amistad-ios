import Foundation

/// El avance de «Seguir viendo» en `UserDefaults` del teléfono, con un formato con versión. Solo guarda, lee y
/// borra: las reglas son de `WatchHistory`. Vive en el paquete para probarlo en Linux; la app le da su
/// `UserDefaults`.
actor DefaultsWatchProgressStore: WatchProgressStore {
    static let key = "messages.watchProgress"

    /// La versión 1 no llevaba de quién es: se descarta.
    private struct Stored: Codable {
        static let currentVersion = 2
        let version: Int
        /// La llave de la cuenta; `nil`, de «nadie».
        let owner: String?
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

    /// - Parameter defaults: el de la app (`.standard`); las pruebas dan uno propio.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() async -> SavedWatchProgress? {
        guard let data = defaults.data(forKey: Self.key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Stored.currentVersion else { return nil }
        return SavedWatchProgress(owner: stored.owner, entries: stored.entries.map(\.progress))
    }

    func save(_ saved: SavedWatchProgress) async {
        let stored = Stored(version: Stored.currentVersion, owner: saved.owner, entries: saved.entries.map(Entry.init))
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.key)
    }

    func clear() async {
        defaults.removeObject(forKey: Self.key)
    }
}
