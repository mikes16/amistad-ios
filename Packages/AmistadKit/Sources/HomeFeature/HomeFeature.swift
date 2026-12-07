import AmistadAPI
import Foundation

/// Inicio: lo que pasa esta semana en la iglesia y la entrada a cada área.
///
/// Hacia la app: `HomeRepository` (dominio), `HomeViewModel` y `HomeScreen` (presentación) y el
/// repositorio real que arma `liveRepository(api:)`. El de GraphQL queda dentro del módulo.
public enum HomeFeature {
    public static func liveRepository(api: GraphQLClient) -> any HomeRepository {
        GraphQLHomeRepository(api: api)
    }
}
