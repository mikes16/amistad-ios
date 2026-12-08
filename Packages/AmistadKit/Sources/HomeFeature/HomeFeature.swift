import AmistadAPI
import Foundation

/// Inicio: lo que pasa esta semana en la iglesia y la entrada a cada área.
///
/// Hacia la app: `HomeRepository` y `FeaturesMemory` (dominio), `HomeViewModel`, `HomeScreen` y `RemoteConfigStore`
/// (presentación), y lo que arman las funciones de aquí. Lo de GraphQL y `UserDefaults` queda dentro del módulo.
public enum HomeFeature {
    public static func liveRepository(api: GraphQLClient) -> any HomeRepository {
        GraphQLHomeRepository(api: api)
    }

    /// Las funciones encendidas de la última configuración, en el `UserDefaults` que dé la app.
    public static func featuresMemory(defaults: UserDefaults) -> any FeaturesMemory {
        DefaultsFeaturesMemory(defaults: defaults)
    }
}
