import AmistadAPI
import Foundation

/// Mensajes: los del canal y sus series, para ver dentro de la app, buscar y retomar («Seguir viendo»).
///
/// Hacia la app: los protocolos del dominio (`MessagesRepository`, `WatchProgressStore`), `WatchHistory`, los view
/// models y pantallas de la presentación, y lo que arman las funciones de aquí. El reproductor lo pone la app en
/// el hueco de `MessageScreen` (este módulo no importa la librería). Lo de GraphQL queda dentro del módulo.
public enum MessagesFeature {
    public static func liveRepository(api: GraphQLClient) -> any MessagesRepository {
        GraphQLMessagesRepository(api: api)
    }

    /// El avance de «Seguir viendo» en el `UserDefaults` que dé la app.
    public static func watchProgressStore(defaults: UserDefaults) -> any WatchProgressStore {
        DefaultsWatchProgressStore(defaults: defaults)
    }
}
