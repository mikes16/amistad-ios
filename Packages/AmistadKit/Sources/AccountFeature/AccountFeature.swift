import AmistadAPI
import Foundation

/// Cuenta: la sesión, entrar, completar el perfil, «Mi cuenta», «Más» y la entrada de Servidores.
///
/// Hacia la app: los protocolos del dominio (`AccountRepository`, `Authenticator`, `AccountSession`,
/// `SessionDevice`), la sesión (`UserSession`), los view models y pantallas de la presentación, y lo que
/// arman las funciones de aquí. Lo de GraphQL queda dentro del módulo.
public enum AccountFeature {
    public static func liveRepository(api: GraphQLClient) -> any AccountRepository {
        GraphQLAccountRepository(api: api)
    }

    /// El nonce de «Iniciar sesión con Apple».
    public static func liveNonces() -> any AppleNonceProviding {
        AppleNonceGenerator()
    }

    /// El token de la sesión para el cliente de la API: lo pide antes de cada llamada y, si la API contesta
    /// `unauthenticated` con el token vigente, la sesión se cierra aquí y lo dice una vez.
    public static func tokenProvider(for session: UserSession) -> any AccessTokenProviding {
        SessionTokens(
            token: { await session.accessToken() },
            rejected: { await session.tokenRejected($0) }
        )
    }
}
