import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import MessagesFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

@Suite("Mensajes: repositorio real")
struct GraphQLMessagesRepositoryTests {
    @Test func firstPageOfAKind() async throws {
        let api = RecordingAPI(responding: try sample("Messages.full"))
        let repository = MessagesFeature.liveRepository(api: api.client)

        let page = try await repository.messages(after: nil, kind: .message)

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "Messages")
        #expect(request.query == (try Operations.messages.document()))
        #expect(request.variables == ["first": .int(20), "kind": .string("message")])
        #expect(request.header("Idempotency-Key") == nil)
        let message = try #require(page.nodes.first)
        #expect(message.id == "message_1")
        #expect(message.kind == .message)
        #expect(message.durationSeconds == 1)
    }

    @Test func nextPageOfWorship() async throws {
        let api = RecordingAPI(responding: try sample("Messages.minimal"))
        let repository = MessagesFeature.liveRepository(api: api.client)

        _ = try await repository.messages(after: "cursor_1", kind: .worship)

        #expect(api.requests.first?.variables == [
            "first": .int(20),
            "after": .string("cursor_1"),
            "kind": .string("worship"),
        ])
    }

    @Test func unknownKindAsksForEverything() async throws {
        let api = RecordingAPI(responding: try sample("Messages.minimal"))
        let repository = MessagesFeature.liveRepository(api: api.client)

        _ = try await repository.messages(after: nil, kind: .unknown)

        #expect(api.requests.first?.variables == ["first": .int(20)])
    }
}
