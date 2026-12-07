import AmistadAPI
import AmistadCore
import Foundation

/// El buzón de avisos contra la API de GraphQL.
struct GraphQLAnnouncementsRepository: AnnouncementsRepository {
    let api: GraphQLClient
    /// Avisos por página.
    var pageSize = 20

    func inbox(after cursor: String?) async throws -> AnnouncementInbox {
        var variables: [String: JSONValue] = ["first": .int(pageSize)]
        if let cursor { variables["after"] = .string(cursor) }
        return try await api.perform(Operations.announcements, variables: variables).announcements.toDomain()
    }

    func announcement(id: Announcement.ID) async throws -> Announcement {
        try await api.perform(Operations.announcement, variables: ["id": .string(id)]).announcement.toDomain()
    }

    func markRead(upTo id: Announcement.ID?) async throws {
        var variables: [String: JSONValue] = [:]
        if let id { variables["upToId"] = .string(id) }
        _ = try await api.perform(Operations.markAnnouncementsRead, variables: variables)
    }

    func markOpened(id: Announcement.ID) async throws {
        _ = try await api.perform(Operations.markAnnouncementOpened, variables: ["id": .string(id)])
    }
}

/// Mis preferencias de notificación contra la API de GraphQL.
struct GraphQLNotificationPreferencesRepository: NotificationPreferencesRepository {
    let api: GraphQLClient

    func preferences() async throws -> NotificationPreferences {
        try await api.perform(Operations.notificationPreferences).notificationPreferences.toDomain()
    }

    func update(eventReminders: Bool?, categories: [String: Bool]) async throws -> NotificationPreferences {
        var input: [String: JSONValue] = [:]
        if let eventReminders { input["eventReminders"] = .bool(eventReminders) }
        if !categories.isEmpty {
            input["categories"] = .array(categories.sorted { $0.key < $1.key }.map { entry in
                .object(["categoryId": .string(entry.key), "enabled": .bool(entry.value)])
            })
        }
        return try await api.perform(Operations.updateNotificationPreferences, variables: ["input": .object(input)])
            .updateNotificationPreferences
            .toDomain()
    }
}

/// El registro del teléfono contra la API de GraphQL.
struct GraphQLDeviceRegistry: DeviceRegistry {
    let api: GraphQLClient

    func register(installationId: String, pushToken: String?) async throws {
        let input: [String: JSONValue] = [
            "app": .string(api.configuration.app.rawValue),
            "platform": .string("ios"),
            "appVersion": .string(api.configuration.appVersion),
            "installationId": .string(installationId),
            "pushToken": pushToken.map(JSONValue.string) ?? .null,
        ]
        _ = try await api.perform(Operations.registerDevice, variables: ["input": .object(input)])
    }

    func unregister(installationId: String) async throws {
        _ = try await api.perform(Operations.unregisterDevice, variables: ["installationId": .string(installationId)])
    }
}

/// Las operaciones de Avisos. Su texto vive en `Data/Operations`.
enum Operations {
    static let announcements = GraphQLOperation<AnnouncementsResponse>("Announcements", bundle: .module)
    static let announcement = GraphQLOperation<AnnouncementResponse>("Announcement", bundle: .module)
    static let markAnnouncementsRead = GraphQLOperation<MarkAnnouncementsReadResponse>("MarkAnnouncementsRead", bundle: .module)
    static let markAnnouncementOpened = GraphQLOperation<MarkAnnouncementOpenedResponse>("MarkAnnouncementOpened", bundle: .module)
    static let notificationPreferences = GraphQLOperation<NotificationPreferencesResponse>("NotificationPreferences", bundle: .module)
    static let updateNotificationPreferences = GraphQLOperation<UpdateNotificationPreferencesResponse>(
        "UpdateNotificationPreferences",
        bundle: .module
    )
    static let registerDevice = GraphQLOperation<RegisterDeviceResponse>("RegisterDevice", bundle: .module)
    static let unregisterDevice = GraphQLOperation<UnregisterDeviceResponse>("UnregisterDevice", bundle: .module)
}
