import AmistadCore
import Foundation

/// Qué avisos recibo. Son de la persona, no de la familia.
public struct NotificationPreferences: Hashable, Sendable {
    public let eventReminders: Bool
    public let categories: [CategoryNotificationPreference]

    public init(eventReminders: Bool, categories: [CategoryNotificationPreference]) {
        self.eventReminders = eventReminders
        self.categories = categories
    }
}

/// Si recibo los avisos de un área.
public struct CategoryNotificationPreference: Identifiable, Hashable, Sendable {
    public let categoryId: String
    public let enabled: Bool
    public let name: LocalizedText

    public var id: String { categoryId }

    public init(categoryId: String, enabled: Bool, name: LocalizedText) {
        self.categoryId = categoryId
        self.enabled = enabled
        self.name = name
    }
}

/// Mis preferencias de notificación. Piden sesión.
public protocol NotificationPreferencesRepository: Sendable {
    func preferences() async throws -> NotificationPreferences

    /// Cambia mis avisos. Lo que no se manda no cambia.
    func update(eventReminders: Bool?, categories: [String: Bool]) async throws -> NotificationPreferences
}
