import Foundation

/// El permiso de notificaciones del teléfono, como le importa a la app.
public enum NotificationPermission: Hashable, Sendable {
    /// Todavía no se le ha preguntado a la persona.
    case notDetermined
    /// Las apagó: solo se pueden encender en Ajustes.
    case denied
    /// Hay permiso (también el provisional y el temporal).
    case authorized
    /// Un estado que iOS agregó después y la app no conoce: no se ofrece nada ni se manda el token.
    case unknown
}

/// El permiso de notificaciones. Lo implementa `PushManager` en la app; lo usan Avisos y Servidores.
@MainActor
public protocol NotificationPermissions: AnyObject {
    var permission: NotificationPermission { get }
    /// Lee el permiso actual.
    func refreshPermission() async
    /// Pide el permiso. Solo cuando la persona toca «Activar notificaciones», nunca al abrir la app.
    func requestPermission() async
}
