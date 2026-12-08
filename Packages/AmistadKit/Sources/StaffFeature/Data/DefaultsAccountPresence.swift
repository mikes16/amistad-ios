import Foundation

/// Cuándo entró cada cuenta en este teléfono, en `UserDefaults`: la llave de la cuenta (un hash, no dice quién es) y la
/// hora en milisegundos, con un formato con versión.
struct DefaultsAccountPresence: AccountPresenceStore {
    static let key = "staff.accounts.seen"

    private struct Stored: Codable {
        static let currentVersion = 1
        let version: Int
        let seen: [String: Int64]
    }

    private nonisolated(unsafe) let defaults: UserDefaults

    /// - Parameter defaults: el de la app (`.standard`); las pruebas dan uno propio.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() async -> [String: Date] {
        guard let data = defaults.data(forKey: Self.key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Stored.currentVersion else { return [:] }
        return stored.seen.mapValues { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
    }

    func save(_ seen: [String: Date]) async -> Bool {
        let stored = Stored(version: Stored.currentVersion, seen: seen.mapValues { Int64(($0.timeIntervalSince1970 * 1000).rounded()) })
        guard let data = try? JSONEncoder().encode(stored) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }
}
