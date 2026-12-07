import AmistadAPI
import Foundation

/// Eventos: la lista de los que vienen, el detalle de uno y «Mis eventos» con sus boletos.
///
/// Hacia la app: `EventsRepository` (dominio), los view models y pantallas de la presentación y el
/// repositorio real que arma `liveRepository(api:)`. El de GraphQL queda dentro del módulo.
public enum EventsFeature {
    public static func liveRepository(api: GraphQLClient) -> any EventsRepository {
        GraphQLEventsRepository(api: api)
    }
}
