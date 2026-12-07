import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import EventsFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

@Suite("Eventos: repositorio real")
struct GraphQLEventsRepositoryTests {
    @Test func firstPageFromADay() async throws {
        let api = RecordingAPI(responding: try sample("Events.full"))
        let repository = EventsFeature.liveRepository(api: api.client)

        let page = try await repository.events(after: nil, from: CalendarDay(year: 2026, month: 12, day: 12))

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "Events")
        #expect(request.query == (try Operations.events.document()))
        #expect(request.variables == ["first": .int(20), "from": .string("2026-12-12")])
        #expect(request.header("Idempotency-Key") == nil)
        let event = try #require(page.nodes.first)
        #expect(event.id == "event_1")
        #expect(event.startsOn == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(event.days.count == 1)
        #expect(page.pageInfo.hasNextPage)
    }

    @Test func nextPageSendsTheCursor() async throws {
        let api = RecordingAPI(responding: try sample("Events.minimal"))
        let repository = EventsFeature.liveRepository(api: api.client)

        _ = try await repository.events(after: "cursor_1", from: CalendarDay(year: 2026, month: 1, day: 5))

        #expect(api.requests.first?.variables == [
            "first": .int(20),
            "from": .string("2026-01-05"),
            "after": .string("cursor_1"),
        ])
    }
}

@Suite("Eventos: el detalle con el repositorio real")
struct GraphQLEventDetailTests {
    @Test func asksForOneEvent() async throws {
        let api = RecordingAPI(responding: try sample("Event.full"))
        let repository = EventsFeature.liveRepository(api: api.client)

        let event = try await repository.event(id: "ev_7")

        let request = try #require(api.requests.first)
        #expect(request.operationName == "Event")
        #expect(request.query == (try Operations.event.document()))
        #expect(request.variables == ["id": .string("ev_7")])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(event.id == "event_1")
        #expect(event.rules.display.blocks == [.agenda])
    }
}
