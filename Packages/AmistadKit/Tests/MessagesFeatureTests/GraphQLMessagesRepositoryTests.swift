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

        let page = try await repository.messages(after: nil, kind: .message, search: nil)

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

        _ = try await repository.messages(after: "cursor_1", kind: .worship, search: nil)

        #expect(api.requests.first?.variables == [
            "first": .int(20),
            "after": .string("cursor_1"),
            "kind": .string("worship"),
        ])
    }

    @Test func unknownKindAsksForEverything() async throws {
        let api = RecordingAPI(responding: try sample("Messages.minimal"))
        let repository = MessagesFeature.liveRepository(api: api.client)

        _ = try await repository.messages(after: nil, kind: .unknown, search: nil)

        #expect(api.requests.first?.variables == ["first": .int(20)])
    }

    @Test func searchMessageSeriesAndSeriesList() async throws {
        let api = RecordingAPI { request in
            switch request.operationName {
            case "Message": return (try? sample("Message.full")) ?? Data()
            case "Series": return (try? sample("Series.full")) ?? Data()
            case "SeriesList": return (try? sample("SeriesList.full")) ?? Data()
            default: return (try? sample("Messages.minimal")) ?? Data()
            }
        }
        let repository = MessagesFeature.liveRepository(api: api.client)

        _ = try await repository.messages(after: nil, kind: .worship, search: "fe")
        let detail = try await repository.message(id: "m_1")
        let series = try await repository.series(id: "se_1")
        let list = try await repository.seriesList(after: "c_1")

        #expect(api.requests.map(\.operationName) == ["Messages", "Message", "Series", "SeriesList"])
        #expect(api.requests[0].variables == ["first": .int(20), "kind": .string("worship"), "search": .string("fe")])
        #expect(api.requests[1].variables == ["id": .string("m_1")])
        #expect(api.requests[2].variables == ["id": .string("se_1")])
        #expect(api.requests[3].variables == ["first": .int(20), "after": .string("c_1")])
        #expect(detail.description == "Message.description")
        #expect(detail.views == 1)
        #expect(series.episodes.first?.id == "message_1")
        #expect(list.nodes.first?.itemCount == 1)
    }

    @Test func emptyDescriptionIsNone() throws {
        let json = #"{"message": {"id": "m", "title": "t", "kind": "message", "url": "u", "youtubeVideoId": "y", "description": ""}}"#
        let response = try JSONDecoder().decode(MessageResponse.self, from: Data(json.utf8))
        #expect(response.message.toDomain().description == nil)
        #expect(response.message.toDomain().views == nil)
    }
}

/// La respuesta real de un mensaje que ya no existe (retirado u oculto): `not_found`.
@MainActor
@Suite("Mensajes: respuesta real del paso 9a")
struct RealMessageResponseTests {
    @Test func aMessageThatIsNoLongerThereIsNotFoundAndTheScreenSaysSo() async throws {
        let api = RecordingAPI(responding: try sample("Real/Message.no-existe"))
        let repository = MessagesFeature.liveRepository(api: api.client)
        do {
            _ = try await repository.message(id: "m_9")
            Issue.record("Debía fallar")
        } catch {
            #expect(AppError(error).code == "not_found")
        }
        let model = MessageViewModel(
            messageId: "m_9", summary: nil, seriesId: nil, repository: repository,
            history: WatchHistory(store: MemoryWatchProgressStore(), session: FixedSession(isSignedIn: false), now: { Date() }), now: { Date() }
        )
        await model.load()
        #expect(model.unavailable == "Este mensaje ya no está disponible.")
    }
}
