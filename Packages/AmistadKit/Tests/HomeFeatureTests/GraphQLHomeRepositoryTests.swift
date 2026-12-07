import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import HomeFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

@Suite("Inicio: repositorio real")
struct GraphQLHomeRepositoryTests {
    @Test func feedFromADay() async throws {
        let api = RecordingAPI(responding: try sample("Home.full"))
        let repository = HomeFeature.liveRepository(api: api.client)

        let feed = try await repository.feed(from: CalendarDay(year: 2026, month: 12, day: 12))

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "Home")
        #expect(request.query == (try Operations.home.document()))
        #expect(request.variables == ["from": .string("2026-12-12")])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(feed.announcements.nodes.count == 1)
        #expect(feed.events.nodes.first?.id == "event_1")
        #expect(feed.config.home.shortcuts.count == 1)
    }

    @Test func mineHasNoVariables() async throws {
        let api = RecordingAPI(responding: try sample("HomeMine.full"))
        let repository = HomeFeature.liveRepository(api: api.client)

        let mine = try await repository.mine()

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "HomeMine")
        #expect(request.query == (try Operations.homeMine.document()))
        #expect(request.variables == [:])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(mine.me.name == "Me.name")
        #expect(mine.registrations.first?.tickets.count == 1)
    }
}
