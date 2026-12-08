import AmistadAPI
import Foundation

/// Grupos: el directorio (por tipo y por zona), el detalle de un grupo y «Quiero unirme».
///
/// Hacia la app: los protocolos del dominio (`GroupsRepository`, `JoinProfileRepository`), los view models y
/// pantallas de la presentación y el repositorio real que arma `liveRepository(api:)`. Mi perfil para la
/// confirmación lo da la app (`JoinProfileRepository`), con la cuenta. El de GraphQL queda dentro del módulo.
public enum GroupsFeature {
    public static func liveRepository(api: GraphQLClient) -> any GroupsRepository {
        GraphQLGroupsRepository(api: api)
    }
}
