import AmistadCore
import Foundation

/// Las funciones encendidas de la última configuración, en `UserDefaults` del teléfono, con un formato con versión.
/// Vive en el paquete para probarlo en Linux; la app le da su `UserDefaults`.
struct DefaultsFeaturesMemory: FeaturesMemory {
    static let key = "config.features"

    private struct Stored: Codable {
        static let currentVersion = 1
        let version: Int
        let familySharing: Bool
        let giving: Bool
        let groups: Bool
        let guestRegistration: Bool
        let registration: Bool
        let wallet: Bool
    }

    private nonisolated(unsafe) let defaults: UserDefaults

    /// - Parameter defaults: el de la app (`.standard`); las pruebas dan uno propio.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func remembered() -> Features? {
        guard let data = defaults.data(forKey: Self.key),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.version == Stored.currentVersion else { return nil }
        return Features(
            familySharing: stored.familySharing,
            giving: stored.giving,
            groups: stored.groups,
            guestRegistration: stored.guestRegistration,
            registration: stored.registration,
            wallet: stored.wallet
        )
    }

    func remember(_ features: Features) {
        let stored = Stored(
            version: Stored.currentVersion,
            familySharing: features.familySharing,
            giving: features.giving,
            groups: features.groups,
            guestRegistration: features.guestRegistration,
            registration: features.registration,
            wallet: features.wallet
        )
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
