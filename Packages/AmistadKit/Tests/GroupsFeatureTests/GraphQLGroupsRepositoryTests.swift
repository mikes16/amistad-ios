import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import GroupsFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

@Suite("Grupos: repositorio real")
struct GraphQLGroupsRepositoryTests {
    @Test func firstPageOfFifty() async throws {
        let api = RecordingAPI(responding: try sample("Groups.full"))
        let repository = GroupsFeature.liveRepository(api: api.client)

        let page = try await repository.groups(after: nil, filter: .all)

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "Groups")
        #expect(request.query == (try Operations.groups.document()))
        #expect(request.variables == ["first": .int(50)])
        #expect(request.header("Idempotency-Key") == nil)
        let group = try #require(page.nodes.first)
        #expect(group.id == "group_1")
        #expect(group.type == .class)
        #expect(group.weekday == 1)
    }

    @Test func nextPageSendsTheCursorAndTheFilters() async throws {
        let api = RecordingAPI(responding: try sample("Groups.minimal"))
        let repository = GroupsFeature.liveRepository(api: api.client)

        _ = try await repository.groups(after: "cursor_1", filter: GroupFilter(type: .smallGroup, zone: "Norte"))

        #expect(api.requests.first?.variables == [
            "first": .int(50), "after": .string("cursor_1"), "type": .string("small_group"), "zone": .string("Norte"),
        ])
    }

    @Test func anUnknownTypeIsNotSent() async throws {
        let api = RecordingAPI(responding: try sample("Groups.minimal"))
        _ = try await GroupsFeature.liveRepository(api: api.client).groups(after: nil, filter: GroupFilter(type: .unknown))
        #expect(api.requests.first?.variables == ["first": .int(50)])
    }

    @Test func oneGroupWithItsDescription() async throws {
        let api = RecordingAPI(responding: try sample("Group.full"))
        let detail = try await GroupsFeature.liveRepository(api: api.client).group(id: "group_1")

        let request = try #require(api.requests.first)
        #expect(request.operationName == "Group")
        #expect(request.query == (try Operations.group.document()))
        #expect(request.variables == ["id": .string("group_1")])
        #expect(detail.group.id == "group_1")
        #expect(detail.description != nil)
    }

    @Test func requestToJoinSendsWhatTheProfileLacksWithoutAKey() async throws {
        let api = RecordingAPI(responding: try sample("RequestToJoinGroup.full"))
        let repository = GroupsFeature.liveRepository(api: api.client)

        let message = try await repository.requestToJoin(groupId: "group_1", name: "Ana", phone: "8441234567")

        let request = try #require(api.requests.first)
        #expect(request.operationName == "RequestToJoinGroup")
        #expect(request.query == (try Operations.requestToJoinGroup.document()))
        #expect(request.variables == ["input": .object(["groupId": .string("group_1"), "name": .string("Ana"), "phone": .string("8441234567")])])
        #expect(request.header("Idempotency-Key") == nil, "La API no la pide: una solicitud repetida contesta lo mismo")
        #expect(message == "GroupJoinRequestReceived.message")

        _ = try await repository.requestToJoin(groupId: "group_1", name: nil, phone: nil)
        #expect(api.requests.last?.variables == ["input": .object(["groupId": .string("group_1")])])
    }
}
