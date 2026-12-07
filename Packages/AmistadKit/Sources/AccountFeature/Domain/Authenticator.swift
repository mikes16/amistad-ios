import AmistadCore
import Foundation

/// Con qué se puede iniciar sesión.
public enum SignInProvider: String, CaseIterable, Hashable, Sendable {
    case apple
    case google
}

/// Por qué no se pudo iniciar sesión.
public enum SignInError: Error, Hashable, Sendable {
    /// La persona cerró la hoja de Apple o de Google. No se muestra como error.
    case cancelled
    /// Esta compilación no tiene la dirección ni la llave pública de Supabase.
    case notConfigured
    /// Lo que entregó Apple no corresponde a esta solicitud (el nonce no coincide).
    case invalidCredential
    /// No hubo conexión.
    case offline
    /// Cualquier otra falla del servicio de inicio de sesión.
    case failed
}

/// El token de la sesión cuando el cliente de la API lo pide.
public enum AccessTokenState: Hashable, Sendable {
    /// Vigente: si estaba por vencer, ya se renovó.
    case valid(String)
    /// Hay sesión, pero ahora no se pudo renovar (sin conexión): la llamada va sin token y la sesión sigue.
    case unavailable
    /// No hay sesión que sirva: nunca hubo, se cerró o el servicio ya no la renueva.
    case signedOut
}

/// El servicio que inicia sesión.
///
/// Lo implementa la app con Supabase Auth (`SupabaseAuthenticator`, el único archivo que importa su SDK);
/// las pruebas y las vistas previas usan `FakeAuthenticator`. No sabe del teléfono ni de la API: de eso se
/// encarga `UserSession`.
public protocol Authenticator: Sendable {
    /// Con qué se puede entrar en esta compilación. Vacío si falta configurar Supabase.
    var providers: [SignInProvider] { get }
    /// Si hay una sesión guardada en el teléfono. Puede estar vencida: se renueva al pedir el token.
    var hasSession: Bool { get }
    /// El token guardado ahora, sin renovarlo. Sirve para saber si un rechazo de la API es del token vigente.
    var currentToken: String? { get }
    /// Entra con lo que entregó «Iniciar sesión con Apple»: su token de identidad y el nonce sin huella.
    func signInWithApple(identityToken: String, nonce: String) async throws
    /// Entra con Google en la hoja web del sistema.
    func signInWithGoogle() async throws
    /// Entra con un token ya emitido (`dev:<uuid>`), contra una API local. Solo en compilaciones de desarrollo.
    func signIn(devToken: String) async
    /// El token para la siguiente llamada a la API.
    func accessToken() async -> AccessTokenState
    /// Cierra la sesión de este teléfono. Si el servicio no contesta, igual la olvida aquí.
    func signOut() async
}
