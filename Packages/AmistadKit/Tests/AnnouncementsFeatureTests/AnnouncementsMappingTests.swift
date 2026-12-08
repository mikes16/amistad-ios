import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AmistadAPI
@testable import AnnouncementsFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

@Suite("Avisos: operaciones y mapeo")
struct AnnouncementsMappingTests {
    @Test func operationsShipWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.announcements.bundle) == [
            "Announcement",
            "Announcements",
            "MarkAnnouncementOpened",
            "MarkAnnouncementsRead",
            "NotificationPreferences",
            "RegisterDevice",
            "UnregisterDevice",
            "UpdateNotificationPreferences",
        ])
        #expect(try Operations.announcements.document().hasPrefix("query Announcements("))
        #expect(try Operations.announcement.document().hasPrefix("query Announcement("))
        #expect(try Operations.markAnnouncementsRead.document().hasPrefix("mutation MarkAnnouncementsRead("))
        #expect(try Operations.markAnnouncementOpened.document().hasPrefix("mutation MarkAnnouncementOpened("))
        #expect(try Operations.notificationPreferences.document().hasPrefix("query NotificationPreferences {"))
        #expect(try Operations.updateNotificationPreferences.document().hasPrefix("mutation UpdateNotificationPreferences("))
        #expect(try Operations.registerDevice.document().hasPrefix("mutation RegisterDevice("))
        #expect(try Operations.unregisterDevice.document().hasPrefix("mutation UnregisterDevice("))
    }

    @Test func inboxResponsesMap() throws {
        let full = try response("Announcements.full", as: AnnouncementsResponse.self).announcements.toDomain()
        #expect(full.nodes.count == 1)
        #expect(full.unreadCount == 1)
        #expect(full.nodes[0].categoryName != nil)
        #expect(full.nodes[0].read == true)
        #expect(full.pageInfo.hasNextPage)

        // La mínima trae un aviso con todo lo opcional en null: así se decodifican también esos opcionales.
        let minimal = try response("Announcements.minimal", as: AnnouncementsResponse.self).announcements.toDomain()
        #expect(minimal.nodes.count == 1)
        let item = try #require(minimal.nodes.first)
        #expect(item.categoryId == nil)
        #expect(item.categoryName == nil)
        #expect(item.eventId == nil)
        #expect(item.read == nil)
        #expect(item.title.en == nil)
        #expect(minimal.unreadCount == nil)
        #expect(minimal.pageInfo.endCursor == nil)
    }

    @Test func announcementResponsesMap() throws {
        let full = try response("Announcement.full", as: AnnouncementResponse.self).announcement.toDomain()
        #expect(full.eventId != nil)
        #expect(full.title.en != nil)

        let minimal = try response("Announcement.minimal", as: AnnouncementResponse.self).announcement.toDomain()
        #expect(minimal.categoryId == nil)
        #expect(minimal.categoryName == nil)
        #expect(minimal.read == nil)
        #expect(minimal.title.en == nil)
    }

    @Test func mutationResponsesDecode() throws {
        for variant in ["full", "minimal"] {
            _ = try response("MarkAnnouncementsRead.\(variant)", as: MarkAnnouncementsReadResponse.self)
            _ = try response("MarkAnnouncementOpened.\(variant)", as: MarkAnnouncementOpenedResponse.self)
            _ = try response("RegisterDevice.\(variant)", as: RegisterDeviceResponse.self)
            _ = try response("UnregisterDevice.\(variant)", as: UnregisterDeviceResponse.self)
        }
    }

    @Test func preferencesResponsesMap() throws {
        let full = try response("NotificationPreferences.full", as: NotificationPreferencesResponse.self)
            .notificationPreferences.toDomain()
        #expect(full.categories.count == 1)

        let minimal = try response("NotificationPreferences.minimal", as: NotificationPreferencesResponse.self)
            .notificationPreferences.toDomain()
        #expect(minimal.categories.count == 1)
        #expect(minimal.categories.first?.name.en == nil)

        let updated = try response("UpdateNotificationPreferences.full", as: UpdateNotificationPreferencesResponse.self)
            .updateNotificationPreferences.toDomain()
        #expect(updated.categories.count == 1)
        let updatedMinimal = try response("UpdateNotificationPreferences.minimal", as: UpdateNotificationPreferencesResponse.self)
            .updateNotificationPreferences.toDomain()
        #expect(updatedMinimal.categories.count == 1)
        #expect(updatedMinimal.categories.first?.name.en == nil)
    }
}
