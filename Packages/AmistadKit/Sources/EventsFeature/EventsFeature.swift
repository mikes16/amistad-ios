import AmistadAPI
import Foundation

/// Eventos: la lista de los que vienen y el detalle de uno. El registro, «Mis eventos» y los boletos son de
/// `RegistrationFeature`; el detalle le deja a la app un hueco para su parte de registro.
///
/// Hacia la app: `EventsRepository` (dominio), los view models y pantallas de la presentación y el
/// repositorio real que arma `liveRepository(api:)`. El de GraphQL queda dentro del módulo.
public enum EventsFeature {
    public static func liveRepository(api: GraphQLClient) -> any EventsRepository {
        GraphQLEventsRepository(api: api)
    }
}
