import AmistadAPI
import Foundation

/// Mensajes: los del canal, del más reciente al más antiguo. Por ahora se abren en YouTube.
///
/// Hacia la app: `MessagesRepository` (dominio), `MessagesViewModel` y `MessagesScreen` (presentación) y el
/// repositorio real que arma `liveRepository(api:)`. El de GraphQL queda dentro del módulo.
public enum MessagesFeature {
    public static func liveRepository(api: GraphQLClient) -> any MessagesRepository {
        GraphQLMessagesRepository(api: api)
    }
}
