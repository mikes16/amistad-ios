import Foundation

/// «Ahora no» del aviso de versión recomendada, en `UserDefaults` del teléfono: la última versión que se pospuso y
/// cuándo. Vive en el paquete para probarlo en Linux; la app le da su `UserDefaults`.
struct DefaultsUpdateReminders: UpdateReminders {
    static let key = "update.dismissed"

    private struct Stored: Codable {
        static let currentVersion = 1
        let format: Int
        let version: String
        /// Milisegundos desde 1970.
        let at: Int64
    }

    private nonisolated(unsafe) let defaults: UserDefaults

    /// - Parameter defaults: el de la app (`.standard`); las pruebas dan uno propio.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func dismissedAt(version: String) -> Date? {
        guard let data = defaults.data(forKey: Self.key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.format == Stored.currentVersion, stored.version == version else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(stored.at) / 1000)
    }

    func dismiss(version: String, at date: Date) {
        let stored = Stored(format: Stored.currentVersion, version: version, at: Int64((date.timeIntervalSince1970 * 1000).rounded()))
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
