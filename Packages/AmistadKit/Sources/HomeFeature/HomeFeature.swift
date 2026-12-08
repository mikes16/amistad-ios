import AmistadAPI
import Foundation

/// Inicio: lo que pasa esta semana en la iglesia y la entrada a cada área.
///
/// Hacia la app: `HomeRepository` y `FeaturesMemory` (dominio), `HomeViewModel`, `HomeScreen` y `RemoteConfigStore`
/// (presentación), y lo que arman las funciones de aquí. Lo de GraphQL y las preferencias del teléfono quedan dentro del módulo.
public enum HomeFeature {
    public static func liveRepository(api: GraphQLClient) -> any HomeRepository {
        GraphQLHomeRepository(api: api)
    }

    /// Las funciones encendidas de la última configuración, en las preferencias del teléfono.
    public static func featuresMemory() -> any FeaturesMemory {
        DefaultsFeaturesMemory()
    }
}
