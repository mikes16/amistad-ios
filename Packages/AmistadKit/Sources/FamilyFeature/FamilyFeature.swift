import AmistadAPI
import Foundation

/// Familia: «Mi familia» (quiénes la forman; agregar, corregir y quitar a quien no tiene cuenta; invitar a otro
/// adulto a unir su cuenta; salir) y «¿Eres tú?» (aceptar una invitación que llegó por enlace).
///
/// Hacia la app: los protocolos del dominio (`FamilyRepository`, `UpcomingRegistrationsRepository`), los view models
/// y pantallas de la presentación y el repositorio real que arma `liveRepository(api:)`. Mis registros próximos (para
/// decir qué eventos impiden quitar a alguien) los da la app, con Registro. El de GraphQL queda dentro del módulo.
public enum FamilyFeature {
    public static func liveRepository(api: GraphQLClient) -> any FamilyRepository {
        GraphQLFamilyRepository(api: api)
    }
}
