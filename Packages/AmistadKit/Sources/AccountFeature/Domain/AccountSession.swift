import AmistadCore
import Foundation

/// La sesión, como la ven las pantallas de Cuenta. La implementa `UserSession`, la única sesión de la app;
/// las demás funcionalidades solo la ven como `SessionStatus`.
@MainActor
public protocol AccountSession: SessionAccount {
    /// Se está cerrando la sesión (dando de baja el teléfono). Las pantallas muestran que trabaja.
    var isSigningOut: Bool { get }
    /// Con qué se puede entrar. Vacío si esta compilación no tiene configurado Supabase.
    var providers: [SignInProvider] { get }
    /// Las identidades de mi cuenta (Apple, Google) y el identificador de su Apple ID: todas las que tiene, no solo con
    /// la que entré esta vez. Con Apple entre ellas, borrar la cuenta pide confirmar con Apple. Ninguna sin sesión.
    var identities: AccountIdentities { get }
    /// Algo que la app le dice una vez a la persona (la sesión terminó, la cuenta se borró). `nil` si no hay.
    var notice: SessionNotice? { get }
    /// El nombre que entregó Apple al entrar por primera vez, para no volver a pedirlo en blanco.
    var suggestedName: String? { get }
    /// La persona ya vio el aviso.
    func dismissNotice()
    func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws
    func signInWithGoogle() async throws
    /// Solo en compilaciones de desarrollo: si no se permite, falla y no abre sesión.
    func signIn(devToken: String) async throws
    /// Sale de la cuenta: da de baja el teléfono primero, mientras el token todavía sirve. Siempre se puede:
    /// si la baja falla o tarda, se sale igual. Si ya se está saliendo, espera a que termine.
    func signOut() async
    /// La API ya borró la cuenta (y con ella el teléfono registrado): la sesión se cierra solo aquí. Si se borró sin
    /// confirmar con Apple (`appleAccessRemains`), el aviso dice cómo quitarle el acceso en Ajustes.
    func endAfterDeletion(appleAccessRemains: Bool) async
    /// La app volvió al frente: si hay una sesión guardada que no se pudo leer al arrancar (el teléfono no
    /// se había desbloqueado), la abre. Mientras hay un inicio de sesión en curso no abre nada: esa sesión
    /// la abre la entrada.
    func restoreIfNeeded()
}

/// Lo que la app le dice una vez a la persona sobre su sesión.
public enum SessionNotice: Hashable, Sendable {
    /// El servicio de inicio de sesión dijo que la sesión ya no existe. Un rechazo de la API, solo, nunca
    /// cierra la sesión.
    case expired
    /// La cuenta se borró desde «Mi cuenta».
    case accountDeleted
    /// La cuenta se borró sin confirmar con Apple («Borrar de todos modos»): la app sigue en «Iniciar sesión con
    /// Apple» de su Apple ID hasta que la persona la quite.
    case accountDeletedAppleAccessRemains

    public var title: String {
        switch self {
        case .expired: return "Tu sesión terminó"
        case .accountDeleted, .accountDeletedAppleAccessRemains: return "Tu cuenta se borró"
        }
    }

    public var message: String {
        switch self {
        case .expired: return "Inicia sesión de nuevo para ver tus boletos, tu familia y tus avisos."
        case .accountDeleted: return "Tu perfil y tus datos de contacto ya no están en Amistad."
        case .accountDeletedAppleAccessRemains:
            return "Tu perfil y tus datos de contacto ya no están en Amistad. Para quitarle a la app el acceso a tu Apple ID, "
                + "ve a \(AppleSettings.signInWithApple)."
        }
    }
}

public extension AccountSession {
    /// Se borró confirmando con Apple, o la cuenta no tenía Apple.
    func endAfterDeletion() async {
        await endAfterDeletion(appleAccessRemains: false)
    }
}

/// El registro del teléfono para notificaciones, en el orden que pide la sesión: al entrar se registra y,
/// al salir, se da de baja antes de cerrar la sesión. Lo implementa `PushManager` en la app.
@MainActor
public protocol SessionDevice: AnyObject, Sendable {
    func syncDevice() async
    func unregisterDevice() async
}

/// Dónde se quita, en el iPhone, el acceso de una app al Apple ID (iOS 17 en adelante).
public enum AppleSettings {
    public static let signInWithApple = "Ajustes → [tu nombre] → Inicio de sesión y seguridad → Iniciar sesión con Apple"
}
