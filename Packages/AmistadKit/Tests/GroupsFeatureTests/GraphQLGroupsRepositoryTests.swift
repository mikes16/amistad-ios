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

        let page = try await repository.groups(after: nil)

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

    @Test func nextPageSendsTheCursor() async throws {
        let api = RecordingAPI(responding: try sample("Groups.minimal"))
        let repository = GroupsFeature.liveRepository(api: api.client)

        _ = try await repository.groups(after: "cursor_1")

        #expect(api.requests.first?.variables == ["first": .int(50), "after": .string("cursor_1")])
    }
}
