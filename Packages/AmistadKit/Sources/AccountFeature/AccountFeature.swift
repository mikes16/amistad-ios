import AmistadAPI
import Foundation

/// Cuenta: entrar y salir, «Más» y la bienvenida de Servidores.
///
/// Hacia la app: `AccountRepository` y `AccountSession` (dominio), los view models y pantallas de la
/// presentación y el repositorio real que arma `liveRepository(api:)`. El de GraphQL queda dentro del módulo.
public enum AccountFeature {
    public static func liveRepository(api: GraphQLClient) -> any AccountRepository {
        GraphQLAccountRepository(api: api)
    }
}
