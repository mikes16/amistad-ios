import AmistadAPI
import Foundation

/// Grupos: el directorio. La dirección exacta se comparte al unirse, no aquí.
///
/// Hacia la app: `GroupsRepository` (dominio), `GroupsViewModel` y `GroupsScreen` (presentación) y el
/// repositorio real que arma `liveRepository(api:)`. El de GraphQL queda dentro del módulo.
public enum GroupsFeature {
    public static func liveRepository(api: GraphQLClient) -> any GroupsRepository {
        GraphQLGroupsRepository(api: api)
    }
}
