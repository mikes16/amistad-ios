import AmistadCore
import Foundation
import Testing
@testable import AmistadAPI
@testable import EventsFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

@Suite("Eventos: operaciones y mapeo")
struct EventsMappingTests {
    @Test func operationShipsWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.events.bundle) == ["Events"])
        #expect(try Operations.events.document().hasPrefix("query Events("))
    }

    @Test func fullResponseMaps() throws {
        let page = try response("Events.full", as: EventsResponse.self).events.toDomain { $0.toDomain() }
        let event = try #require(page.nodes.first)
        #expect(event.summary != nil)
        #expect(event.location?.room != nil)
        #expect(event.days.first?.startTime != nil)
        #expect(event.endsOn == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(event.status == .cancelled, "El primer valor del schema; lo que no se conoce sería .unknown")
    }

    @Test func minimalResponseMaps() throws {
        // Un evento con todo lo opcional en null, también en sus días.
        let page = try response("Events.minimal", as: EventsResponse.self).events.toDomain { $0.toDomain() }
        #expect(page.nodes.count == 1)
        let event = try #require(page.nodes.first)
        #expect(event.title.en == nil)
        #expect(event.summary == nil)
        #expect(event.imageUrl == nil)
        #expect(event.location == nil)
        #expect(event.category.name.en == nil)
        let day = try #require(event.days.first)
        #expect(day.startTime == nil)
        #expect(day.secondStartTime == nil)
        #expect(day.endTime == nil)
        #expect(page.pageInfo.endCursor == nil)
    }
}

@MainActor
@Suite("Eventos: lista")
struct EventsViewModelTests {
    @Test func loadsFromToday() async {
        let repository = FakeEventsRepository()
        let model = EventsViewModel(repository: repository, now: { Sample.now })
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state.value?.items == EventCard.samples)
        #expect(!model.hasMore)
        #expect(await repository.requests.map(\.day) == [CalendarDay(year: 2026, month: 12, day: 12)])
    }

    @Test func emptyAndError() async {
        let empty = EventsViewModel(repository: FakeEventsRepository(events: []), now: { Sample.now })
        await empty.load()
        #expect(empty.state == .empty)

        let failing = EventsViewModel(repository: FakeEventsRepository(failing: true), now: { Sample.now })
        await failing.load()
        #expect(failing.state == .failed(AppError(.offline)))
    }

    @Test func pagesUntilTheEnd() async {
        let repository = FakeEventsRepository(pageSize: 2)
        let model = EventsViewModel(repository: repository, now: { Sample.now })
        await model.load()
        await model.loadMore()
        await model.loadMore()
        #expect(model.state.value?.items.map(\.id) == ["ev_1", "ev_2", "ev_3"])
        #expect(await repository.requests.map(\.cursor) == [nil, "2"])
    }
}

@MainActor
@Suite("Eventos: detalle, mis eventos y boletos")
struct EventScreensTests {
    @Test func detailHasItsTexts() {
        let detail = EventDetailViewModel(event: EventCard.samples[1]).detail
        #expect(detail.overline == "Jóvenes")
        #expect(detail.title == "Retiro de jóvenes")
        #expect(!detail.isCancelled)
        #expect(detail.days.count == 1)
        #expect(detail.place?.title == "Campamento Arteaga")
        #expect(detail.place?.subtitle == "Salón principal")
        #expect(detail.summary == "Tres días para descansar, convivir y escuchar.")
        #expect(detail.mapsURL == nil)

        let cancelled = EventDetailViewModel(event: EventCard.samples[2]).detail
        #expect(cancelled.isCancelled)
        #expect(cancelled.summary == nil)
        #expect(cancelled.place == nil)
    }

    @Test func myEventsFollowsHome() {
        var registrations = MyRegistration.samples
        let model = MyEventsViewModel(registrations: { registrations })

        let rows = model.state.value ?? []
        #expect(rows.map(\.title) == ["Retiro de jóvenes", "Congreso de mujeres"])
        #expect(rows.map { $0.badge?.text } == ["Confirmado", "Pago pendiente"])

        registrations = []
        #expect(model.state == .empty)
    }

    @Test func ticketsAreNumbered() {
        let model = TicketsViewModel(registration: MyRegistration.samples[0])
        #expect(model.navigationTitle == "Boletos")
        #expect(model.eventTitle == "Retiro de jóvenes")
        #expect(model.state.value?.map(\.label) == ["Boleto 1 de 2", "Pase 2 de 2"])
        #expect(model.state.value?.first?.time != nil)
        #expect(model.state.value?.last?.time == nil)

        let none = TicketsViewModel(registration: MyRegistration.samples[1])
        #expect(none.state == .empty)
        #expect(none.navigationTitle == "Boletos")
    }
}
