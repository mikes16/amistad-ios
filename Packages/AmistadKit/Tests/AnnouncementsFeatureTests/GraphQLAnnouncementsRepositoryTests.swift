import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AnnouncementsFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

// Ninguna de estas mutaciones crea registros, pagos, entradas ni ventas: ninguna lleva `Idempotency-Key`.

@Suite("Avisos: repositorio real")
struct GraphQLAnnouncementsRepositoryTests {
    @Test func inboxFirstPage() async throws {
        let api = RecordingAPI(responding: try sample("Announcements.full"))
        let repository = AnnouncementsFeature.liveRepository(api: api.client)

        let inbox = try await repository.inbox(after: nil)

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "Announcements")
        #expect(request.query == (try Operations.announcements.document()))
        #expect(request.variables == ["first": .int(20)])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(inbox.nodes.first?.id == "announcement_1")
        #expect(inbox.unreadCount == 1)
        #expect(inbox.pageInfo.hasNextPage)
    }

    @Test func inboxNextPageSendsTheCursor() async throws {
        let api = RecordingAPI(responding: try sample("Announcements.minimal"))
        let repository = AnnouncementsFeature.liveRepository(api: api.client)

        _ = try await repository.inbox(after: "cursor_1")

        #expect(api.requests.first?.variables == ["first": .int(20), "after": .string("cursor_1")])
    }

    @Test func oneAnnouncement() async throws {
        let api = RecordingAPI(responding: try sample("Announcement.full"))
        let repository = AnnouncementsFeature.liveRepository(api: api.client)

        let announcement = try await repository.announcement(id: "an_7")

        let request = try #require(api.requests.first)
        #expect(request.operationName == "Announcement")
        #expect(request.query == (try Operations.announcement.document()))
        #expect(request.variables == ["id": .string("an_7")])
        #expect(announcement.id == "announcement_1")
        #expect(announcement.title.en == "LocalizedText.en")
    }

    @Test func markReadUpToAnAnnouncement() async throws {
        let api = RecordingAPI(responding: try sample("MarkAnnouncementsRead.full"))
        let repository = AnnouncementsFeature.liveRepository(api: api.client)

        try await repository.markRead(upTo: "an_9")
        try await repository.markRead(upTo: nil)

        #expect(api.requests.count == 2)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "MarkAnnouncementsRead")
        #expect(request.query == (try Operations.markAnnouncementsRead.document()))
        #expect(request.variables == ["upToId": .string("an_9")])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(api.requests.last?.variables == [:], "Sin aviso: todo lo enviado hasta ahora")
    }

    @Test func markOpened() async throws {
        let api = RecordingAPI(responding: try sample("MarkAnnouncementOpened.full"))
        let repository = AnnouncementsFeature.liveRepository(api: api.client)

        try await repository.markOpened(id: "an_3")

        let request = try #require(api.requests.first)
        #expect(request.operationName == "MarkAnnouncementOpened")
        #expect(request.query == (try Operations.markAnnouncementOpened.document()))
        #expect(request.variables == ["id": .string("an_3")])
        #expect(request.header("Idempotency-Key") == nil)
    }
}

@Suite("Avisos: preferencias reales")
struct GraphQLNotificationPreferencesRepositoryTests {
    @Test func preferencesHaveNoVariables() async throws {
        let api = RecordingAPI(responding: try sample("NotificationPreferences.full"))
        let repository = AnnouncementsFeature.livePreferencesRepository(api: api.client)

        let preferences = try await repository.preferences()

        let request = try #require(api.requests.first)
        #expect(request.operationName == "NotificationPreferences")
        #expect(request.query == (try Operations.notificationPreferences.document()))
        #expect(request.variables == [:])
        #expect(preferences.eventReminders)
        #expect(preferences.categories.first?.categoryId == "categorynotificationpreference_1")
    }

    @Test func updateSendsSortedCategories() async throws {
        let api = RecordingAPI(responding: try sample("UpdateNotificationPreferences.full"))
        let repository = AnnouncementsFeature.livePreferencesRepository(api: api.client)

        let updated = try await repository.update(eventReminders: false, categories: ["c_2": false, "c_1": true])

        let request = try #require(api.requests.first)
        #expect(request.operationName == "UpdateNotificationPreferences")
        #expect(request.query == (try Operations.updateNotificationPreferences.document()))
        #expect(request.variables == [
            "input": .object([
                "eventReminders": .bool(false),
                "categories": .array([
                    .object(["categoryId": .string("c_1"), "enabled": .bool(true)]),
                    .object(["categoryId": .string("c_2"), "enabled": .bool(false)]),
                ]),
            ]),
        ])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(updated.categories.count == 1)
    }

    @Test func updateWithNothingSendsAnEmptyInput() async throws {
        let api = RecordingAPI(responding: try sample("UpdateNotificationPreferences.minimal"))
        let repository = AnnouncementsFeature.livePreferencesRepository(api: api.client)

        _ = try await repository.update(eventReminders: nil, categories: [:])

        #expect(api.requests.first?.variables == ["input": .object([:])])
    }
}

@Suite("Avisos: registro real del teléfono")
struct GraphQLDeviceRegistryTests {
    @Test func registerWithoutTokenSendsNull() async throws {
        let api = RecordingAPI(responding: try sample("RegisterDevice.full"))
        let registry = AnnouncementsFeature.liveDeviceRegistry(api: api.client)

        try await registry.register(installationId: "inst_1", pushToken: nil)

        let request = try #require(api.requests.first)
        #expect(request.operationName == "RegisterDevice")
        #expect(request.query == (try Operations.registerDevice.document()))
        #expect(request.variables == [
            "input": .object([
                "app": .string("amistad"),
                "platform": .string("ios"),
                "appVersion": .string("1.2.3"),
                "installationId": .string("inst_1"),
                "pushToken": .null,
            ]),
        ])
        #expect(request.header("Idempotency-Key") == nil)
    }

    @Test func registerWithTokenFromServidores() async throws {
        let api = RecordingAPI(responding: try sample("RegisterDevice.minimal"), app: .servidores, appVersion: "2.0.0")
        let registry = AnnouncementsFeature.liveDeviceRegistry(api: api.client)

        try await registry.register(installationId: "inst_2", pushToken: "apns_token")

        #expect(api.requests.first?.variables == [
            "input": .object([
                "app": .string("servidores"),
                "platform": .string("ios"),
                "appVersion": .string("2.0.0"),
                "installationId": .string("inst_2"),
                "pushToken": .string("apns_token"),
            ]),
        ])
    }

    @Test func unregister() async throws {
        let api = RecordingAPI(responding: try sample("UnregisterDevice.full"))
        let registry = AnnouncementsFeature.liveDeviceRegistry(api: api.client)

        try await registry.unregister(installationId: "inst_1")

        let request = try #require(api.requests.first)
        #expect(request.operationName == "UnregisterDevice")
        #expect(request.query == (try Operations.unregisterDevice.document()))
        #expect(request.variables == ["installationId": .string("inst_1")])
        #expect(request.header("Idempotency-Key") == nil)
    }
}
