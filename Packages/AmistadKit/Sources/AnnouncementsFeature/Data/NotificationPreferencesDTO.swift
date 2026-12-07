import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `NotificationPreferences`.
struct NotificationPreferencesResponse: Decodable, Sendable {
    let notificationPreferences: NotificationPreferencesDTO
}

/// Respuesta de `UpdateNotificationPreferences`.
struct UpdateNotificationPreferencesResponse: Decodable, Sendable {
    let updateNotificationPreferences: NotificationPreferencesDTO
}

struct NotificationPreferencesDTO: Decodable, Sendable {
    let eventReminders: Bool
    let categories: [CategoryDTO]

    struct CategoryDTO: Decodable, Sendable {
        let categoryId: String
        let enabled: Bool
        let name: LocalizedTextDTO
    }

    func toDomain() -> NotificationPreferences {
        NotificationPreferences(
            eventReminders: eventReminders,
            categories: categories.map {
                CategoryNotificationPreference(categoryId: $0.categoryId, enabled: $0.enabled, name: $0.name.toDomain())
            }
        )
    }
}
