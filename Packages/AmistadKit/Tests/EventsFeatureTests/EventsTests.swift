import AmistadCore
import AmistadTestSupport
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
    @Test func operationsShipWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.events.bundle) == ["Event", "Events"])
        #expect(try Operations.events.document().hasPrefix("query Events("))
        #expect(try Operations.event.document().hasPrefix("query Event("))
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

    @Test func fullEventMaps() throws {
        let event = try response("Event.full", as: EventDetailResponse.self).event.toDomain()
        #expect(event.id == "event_1")
        #expect(event.description?.es == "LocalizedText.es")
        #expect(event.card.days.first?.note?.es == "LocalizedText.es")
        let session = try #require(event.sessions.first)
        #expect(session.title != nil && session.room != nil && session.endsAt != nil)
        #expect(session.capacity == 1 && session.available == 1)
        #expect(session.isCancelled, "Con `cancelledAt` la función está cancelada")
        let item = try #require(event.agenda.first)
        #expect(item.speaker == "AgendaItem.speaker")
        #expect(item.startsAt != nil)
        #expect(event.guests.first?.photoUrl == "https://example.org/eventguest/photoUrl")
        let rules = event.rules
        #expect(rules.registration.enabled && rules.registration.open && rules.registration.waitlist)
        #expect(rules.registration.opensAt != nil && rules.registration.closesAt != nil)
        #expect(rules.registration.maxPartySize == 1)
        #expect(rules.payment.methods == [.card])
        #expect(rules.payment.payLater.enabled)
        #expect(rules.payment.payLater.payBy != nil)
        #expect(rules.payment.payLater.deposit == .fixed)
        #expect(rules.pricing.badge?.es == "LocalizedText.es")
        let tier = try #require(rules.pricing.tiers.first)
        #expect(tier.amount == 1 && tier.current && tier.kind == .advance && tier.channel == .any)
        #expect(tier.ageMin == 1 && tier.ageMax == 1)
        #expect(rules.display.blocks == [.agenda])
        #expect(rules.display.included.count == 1)
    }

    @Test func minimalEventMaps() throws {
        // Todo lo opcional en null.
        let event = try response("Event.minimal", as: EventDetailResponse.self).event.toDomain()
        #expect(event.description == nil)
        #expect(event.card.location == nil)
        #expect(event.card.days.first?.note == nil)
        let session = try #require(event.sessions.first)
        #expect(session.title == nil && session.room == nil && session.endsAt == nil && session.dayId == nil)
        #expect(session.available == nil)
        #expect(!session.isCancelled)
        #expect(session.availability == .open, "Sin cupo: siempre hay lugar")
        #expect(event.agenda.first?.startsAt == nil)
        #expect(event.guests.first?.from == nil)
        #expect(event.rules.registration.available == nil)
        #expect(event.rules.registration.maxPartySize == nil)
        #expect(event.rules.payment.payLater.payBy == nil)
        #expect(event.rules.pricing.badge == nil)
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
@Suite("Eventos: detalle")
struct EventDetailTests {
    @Test func paintsTheCardWhileTheEventArrives() async {
        let repository = FakeEventsRepository()
        let model = EventDetailViewModel(event: EventCard.samples[1], repository: repository)

        let card = model.state.value
        #expect(card?.overline == "Jóvenes")
        #expect(card?.title == "Retiro de jóvenes")
        #expect(card?.days.map(\.subtitle) == [Fmt.hours(of: EventCard.samples[1].days[0])])
        #expect(card?.place?.title == "Campamento Arteaga")
        #expect(card?.place?.subtitle == "Salón principal")
        #expect(card?.about == "Tres días para descansar, convivir y escuchar.")
        #expect(card?.blocks == [], "Los bloques llegan con el evento completo")
        #expect(model.event == nil)

        await model.load()

        #expect(model.event == .retreat)
        #expect(await repository.detailRequests == ["ev_2"])
        let detail = model.state.value
        #expect(detail?.about == "Tres días para descansar, convivir y escuchar. Incluye hospedaje y comidas.")
        #expect(detail?.blocks.map(\.title) == ["Agenda", "Invitados", "Qué incluye"])
    }

    @Test func blocksFollowTheEventOrder() async throws {
        let model = EventDetailViewModel(event: EventCard.samples[1], repository: FakeEventsRepository())
        await model.load()
        let blocks = try #require(model.state.value?.blocks)

        guard case .agenda(let days) = blocks[0] else {
            Issue.record("La agenda va primero")
            return
        }
        #expect(days.map(\.title) == [Fmt.longDay(Sample.date("2026-12-19T00:00:00Z"))])
        #expect(days.first?.title?.hasPrefix("Viernes 18") == true, "El viernes en Saltillo, aunque en UTC ya sea sábado")
        #expect(days.first?.items.map(\.time) == Event.retreat.agenda.map { $0.startsAt.map(Fmt.time) })
        #expect(days.first?.items.map(\.detail) == ["Salón principal", "Pastor Daniel Garza"])
        #expect(blocks[1] == .guests([.init(id: "gu_1", name: "Daniel Garza", from: "Monterrey", photoURL: nil)]))
        #expect(blocks[2] == .included(["Hospedaje dos noches", "Comidas"]))
    }

    @Test func sessionsShowTheirPlaces() async throws {
        let model = EventDetailViewModel(id: Event.play.id, repository: FakeEventsRepository())
        #expect(model.state == .loading, "Sin tarjeta, carga")
        await model.load()

        let detail = try #require(model.state.value)
        #expect(detail.days.first?.subtitle == Fmt.times(of: Event.play.card.days[0]))
        #expect(detail.days.first?.note == "Llega 15 minutos antes.")
        #expect(detail.place?.subtitle == "Auditorio A · Blvd. Ejemplo 100, Saltillo")
        #expect(detail.place?.mapsURL?.absoluteString == "https://maps.example.org/amistad")
        guard case .sessions(let sessions) = detail.blocks.first else {
            Issue.record("Funciones")
            return
        }
        #expect(sessions.map(\.title) == Event.play.sessions.map { Fmt.time($0.startsAt) })
        #expect(sessions.map(\.availability.text) == ["Disponible", "Lleno"])
    }

    @Test func emptyAndUnknownBlocksAreSkipped() async throws {
        let event = Event(
            card: Event.retreat.card,
            description: nil,
            agenda: [],
            guests: Event.retreat.guests,
            sessions: [],
            rules: EventRules(
                registration: Event.retreat.rules.registration,
                payment: Event.retreat.rules.payment,
                pricing: Event.retreat.rules.pricing,
                display: DisplayRules(blocks: [.unknown, .agenda, .guests, .guests, .sessions], included: [])
            )
        )
        let model = EventDetailViewModel(id: event.id, repository: FakeEventsRepository(details: [event]))
        await model.load()
        #expect(model.state.value?.blocks.map(\.id) == ["guests"])
    }

    @Test func aFailureKeepsTheCardAndExplains() async {
        let repository = FakeEventsRepository(failing: true)
        let model = EventDetailViewModel(event: EventCard.samples[1], repository: repository)

        await model.load()

        #expect(model.state.value?.title == "Retiro de jóvenes")
        #expect(model.detailError == AppError(.offline))
        #expect(model.event == nil)

        await repository.setFailure(nil)
        await model.load()
        #expect(model.detailError == nil)
        #expect(model.event == .retreat)
    }

    @Test func withoutACardAFailureIsShown() async {
        let model = EventDetailViewModel(id: "ev_x", repository: FakeEventsRepository())
        await model.load()
        #expect(model.state == .failed(AppError(.failed, code: "not_found")))
        #expect(model.detailError == nil)
    }
}
