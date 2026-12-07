import AmistadAPI
import Foundation

/// Respuesta de `RegisterDevice`.
struct RegisterDeviceResponse: Decodable, Sendable {
    let registerDevice: DeviceDTO

    /// El teléfono registrado. La app no usa la respuesta; se decodifica para que un cambio en la API se note.
    struct DeviceDTO: Decodable, Sendable {
        let id: String
        let installationId: String
        let hasPushToken: Bool
    }
}

/// Respuesta de `UnregisterDevice`.
struct UnregisterDeviceResponse: Decodable, Sendable {
    let unregisterDevice: Bool
}
