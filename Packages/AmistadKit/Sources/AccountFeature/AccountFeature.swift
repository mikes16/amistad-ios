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

    /// Mantenimiento y la regla de versión (`ServiceStatus`), para la compuerta de toda la app.
    public static func liveServiceStatus(api: GraphQLClient) -> any ServiceStatusRepository {
        GraphQLServiceStatusRepository(api: api)
    }

    /// Cuándo se pospuso el aviso de una versión recomendada, en las preferencias del teléfono.
    public static func updateReminders() -> any UpdateReminders {
        DefaultsUpdateReminders()
    }

    /// El nonce de «Iniciar sesión con Apple».
    public static func liveNonces() -> any AppleNonceProviding {
        AppleNonceGenerator()
    }

    /// La llave de una cuenta (`SessionAccount.accountKey`) a partir de su identificador estable (el usuario del
    /// servicio de sesión): su sha256 con un prefijo de la app. La misma cada vez para la misma cuenta, y no se
    /// puede volver de ella al identificador. La usa el `Authenticator` de la app.
    public static func accountKey(for accountId: String) -> String {
        Hashing.sha256Hex("amistad-cuenta:\(accountId)")
    }

    /// Las identidades de una cuenta (sus proveedores y el identificador de su Apple ID), del usuario de la sesión de
    /// Supabase codificado como lo guarda su SDK (el JSON de GoTrue). Lo usa el `Authenticator` de la app.
    public static func identities(ofSessionUser json: Data) -> AccountIdentities {
        SessionIdentities.read(json)
    }

    /// El token de la sesión para el cliente de la API: lo pide antes de cada llamada y, si la API contesta
    /// `unauthenticated`, la sesión decide (ver `UserSession.tokenRejected(_:)`).
    public static func tokenProvider(for session: UserSession) -> any AccessTokenProviding {
        SessionTokens(
            credential: { await session.credential() },
            rejected: { await session.tokenRejected($0) }
        )
    }
}
