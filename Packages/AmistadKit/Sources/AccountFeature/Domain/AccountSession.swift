import AmistadCore
import Foundation

/// La sesión, como la ven las pantallas de Cuenta. La implementa `UserSession`, la única sesión de la app;
/// las demás funcionalidades solo la ven como `SessionStatus`.
@MainActor
public protocol AccountSession: SessionStatus {
    /// Con qué se puede entrar. Vacío si esta compilación no tiene configurado Supabase.
    var providers: [SignInProvider] { get }
    /// Algo que la app le dice una vez a la persona (la sesión terminó, la cuenta se borró). `nil` si no hay.
    var notice: SessionNotice? { get }
    /// El nombre que entregó Apple al entrar por primera vez, para no volver a pedirlo en blanco.
    var suggestedName: String? { get }
    /// La persona ya vio el aviso.
    func dismissNotice()
    func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws
    func signInWithGoogle() async throws
    /// Solo en compilaciones de desarrollo.
    func signIn(devToken: String) async
    /// Sale de la cuenta: da de baja el teléfono primero, mientras el token todavía sirve.
    func signOut() async
    /// La API ya borró la cuenta (y con ella el teléfono registrado): la sesión se cierra solo aquí.
    func endAfterDeletion() async
}

/// Lo que la app le dice una vez a la persona sobre su sesión.
public enum SessionNotice: Hashable, Sendable {
    /// La API rechazó el token, o el servicio de inicio de sesión ya no lo renueva.
    case expired
    /// La cuenta se borró desde «Mi cuenta».
    case accountDeleted

    public var title: String {
        switch self {
        case .expired: return "Tu sesión terminó"
        case .accountDeleted: return "Tu cuenta se borró"
        }
    }

    public var message: String {
        switch self {
        case .expired: return "Inicia sesión de nuevo para ver tus boletos, tu familia y tus avisos."
        case .accountDeleted: return "Tu perfil y tus datos de contacto ya no están en Amistad."
        }
    }
}

/// El registro del teléfono para notificaciones, en el orden que pide la sesión: al entrar se registra y,
/// al salir, se da de baja antes de cerrar la sesión. Lo implementa `PushManager` en la app.
@MainActor
public protocol SessionDevice: AnyObject {
    func syncDevice() async
    func unregisterDevice() async
}
