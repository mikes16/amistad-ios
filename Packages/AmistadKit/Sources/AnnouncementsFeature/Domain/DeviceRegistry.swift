import Foundation

/// El registro de este teléfono para recibir notificaciones. Lo usa `PushManager` en la app.
public protocol DeviceRegistry: Sendable {
    /// Registra este teléfono con la cuenta. Pide sesión.
    /// - Parameters:
    ///   - installationId: id que la app genera una vez y no cambia.
    ///   - pushToken: token de Firebase Cloud Messaging (no el de APNs); `nil` si la persona no dio permiso.
    func register(installationId: String, pushToken: String?) async throws

    /// Da de baja este teléfono, al cerrar sesión.
    func unregister(installationId: String) async throws
}
