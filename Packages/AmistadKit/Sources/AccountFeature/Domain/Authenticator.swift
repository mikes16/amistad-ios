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

/// Lo que contestó el servicio al pedirle renovar la sesión a la fuerza.
public enum RefreshResult: Hashable, Sendable {
    /// Renovada: el token nuevo.
    case renewed(String)
    /// El servicio dice que la sesión ya no existe (y ya la borró del teléfono).
    case sessionEnded
    /// No se pudo renovar ahora (sin conexión, el servicio falló): la sesión sigue guardada.
    case failed
}

/// Lo que la sesión le da al cliente de la API para una llamada.
public enum RequestCredential: Hashable, Sendable {
    case token(String)
    /// Hay sesión, pero ahora no hay token: la llamada va sin él y la sesión sigue.
    case unavailable
    /// No hay sesión: la llamada va como pública.
    case signedOut
}

/// Qué hacer con una llamada cuyo token rechazó la API.
public enum RejectionOutcome: Hashable, Sendable {
    /// La sesión se renovó: repetir la llamada una vez con este token.
    case retry(String)
    /// La sesión terminó (el servicio dijo que ya no existe).
    case sessionEnded
    /// No se pudo confirmar: la llamada falla y la sesión sigue.
    case unverified
}

/// El servicio que inicia sesión.
///
/// Lo implementa la app con Supabase Auth (`SupabaseAuthenticator`, el único archivo que importa su SDK);
/// las pruebas y las vistas previas usan `FakeAuthenticator`. No sabe del teléfono ni de la API: de eso se
/// encarga `UserSession`.
public protocol Authenticator: Sendable {
    /// Con qué se puede entrar en esta compilación. Vacío si falta configurar Supabase.
    var providers: [SignInProvider] { get }
    /// Las identidades de la cuenta guardada ahora, según lo que el servicio sabe de ella: todas las que tiene (Apple,
    /// Google), no solo con la que entró esta vez. Vacío sin sesión o con un token de desarrollo.
    var linkedProviders: Set<SignInProvider> { get }
    /// Si hay una sesión guardada en el teléfono. Puede estar vencida: se renueva al pedir el token.
    var hasSession: Bool { get }
    /// El token guardado ahora, sin renovarlo. Sirve para saber si un rechazo de la API es del token vigente.
    var currentToken: String? { get }
    /// Una llave estable de la cuenta guardada ahora: la huella de su identificador (el usuario del servicio, o
    /// el token de desarrollo) hecha con `AccountFeature.accountKey(for:)`, que no se puede revertir. La misma al
    /// renovar el token y al reiniciar; `nil` sin sesión guardada.
    var accountKey: String? { get }
    /// Entra con lo que entregó «Iniciar sesión con Apple»: su token de identidad y el nonce sin huella.
    func signInWithApple(identityToken: String, nonce: String) async throws
    /// Entra con Google en la hoja web del sistema.
    func signInWithGoogle() async throws
    /// Entra con un token ya emitido (`dev:<uuid>`), contra una API local. Solo en compilaciones de
    /// desarrollo: si no se permite, falla con `SignInError.notConfigured` y no abre sesión.
    func signIn(devToken: String) async throws
    /// El token para la siguiente llamada a la API.
    func accessToken() async -> AccessTokenState
    /// Renueva la sesión ya, aunque el token guardado no haya vencido: la API lo rechazó. Un token de
    /// desarrollo no se renueva: si la API lo rechaza, ya no sirve (`sessionEnded`).
    func refresh() async -> RefreshResult
    /// Cierra la sesión de este teléfono. Si el servicio no contesta, igual la olvida aquí.
    func signOut() async
}
