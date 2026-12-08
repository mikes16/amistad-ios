import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AmistadAPI
@testable import MessagesFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

@Suite("Mensajes: operaciones y mapeo")
struct MessagesMappingTests {
    @Test func operationShipsWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.messages.bundle) == ["Message", "Messages", "Series", "SeriesList"])
        #expect(try Operations.messages.document().hasPrefix("query Messages("))
    }

    @Test func responsesMap() throws {
        let full = try response("Messages.full", as: MessagesResponse.self).messages.toDomain { $0.toDomain() }
        let message = try #require(full.nodes.first)
        #expect(message.kind == .message)
        #expect(message.durationSeconds == 1)
        #expect(message.publishedAt != nil)
        #expect(message.thumbnailUrl != nil)

        let minimal = try response("Messages.minimal", as: MessagesResponse.self).messages.toDomain { $0.toDomain() }
        #expect(minimal.nodes.count == 1)
        let bare = try #require(minimal.nodes.first)
        #expect(bare.thumbnailUrl == nil)
        #expect(bare.durationSeconds == nil)
        #expect(bare.publishedAt == nil)
    }
}

@MainActor
@Suite("Mensajes: lista")
struct MessagesViewModelTests {
    @Test func loadsSermonsOnly() async {
        let repository = FakeMessagesRepository()
        let model = MessagesViewModel(repository: repository, now: { Sample.now })
        #expect(model.state == .loading)

        await model.load()

        #expect(model.rows.map(\.id) == ["m_1", "m_2"])
        #expect(model.rows[0].detail.hasPrefix("42 min · "))
        #expect(model.rows[0].message.youtubeVideoId == "abc", "Se abre en la app")
        #expect(await repository.requests.map(\.kind) == [.message])
    }

    @Test func emptyAndError() async {
        let empty = MessagesViewModel(repository: FakeMessagesRepository(messages: []), now: { Sample.now })
        await empty.load()
        #expect(empty.state == .empty)
        #expect(empty.rows.isEmpty)

        let failing = MessagesViewModel(repository: FakeMessagesRepository(failing: true), now: { Sample.now })
        await failing.load()
        #expect(failing.state == .failed(AppError(.offline)))
    }

    @Test func pagesUntilTheEnd() async {
        let repository = FakeMessagesRepository(pageSize: 1)
        let model = MessagesViewModel(repository: repository, now: { Sample.now })
        await model.load()
        #expect(model.hasMore)
        await model.loadMore()
        #expect(model.rows.map(\.id) == ["m_1", "m_2"])
        #expect(!model.hasMore)
    }
}
