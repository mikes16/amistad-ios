import AmistadAPI
import Foundation

/// Avisos: el buzón, el detalle de un aviso, mis preferencias de notificación y el registro del teléfono.
///
/// Hacia la app: los protocolos del dominio, los view models y pantallas de la presentación y los
/// repositorios reales que arman estas funciones. Los de GraphQL quedan dentro del módulo.
public enum AnnouncementsFeature {
    public static func liveRepository(api: GraphQLClient) -> any AnnouncementsRepository {
        GraphQLAnnouncementsRepository(api: api)
    }

    public static func livePreferencesRepository(api: GraphQLClient) -> any NotificationPreferencesRepository {
        GraphQLNotificationPreferencesRepository(api: api)
    }

    public static func liveDeviceRegistry(api: GraphQLClient) -> any DeviceRegistry {
        GraphQLDeviceRegistry(api: api)
    }
}
