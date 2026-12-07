import AmistadCore
import Foundation
import Testing
@testable import EventsFeature

/// Un evento con estos días, en el lugar de ejemplo.
private func card(_ days: [EventDay], status: EventStatus = .published) -> EventCard {
    let base = EventCard.samples[0]
    return EventCard(
        id: "ev_x",
        title: LocalizedText(es: "Congreso de matrimonios"),
        summary: nil,
        imageUrl: nil,
        startsOn: days.first?.date ?? Sample.day("2026-12-18"),
        endsOn: days.last?.date ?? Sample.day("2026-12-18"),
        status: status,
        type: .conference,
        category: base.category,
        location: base.location,
        days: days
    )
}

private func day(_ iso: String, _ start: String?, end: String? = nil, second: String? = nil) -> EventDay {
    EventDay(id: "d_\(iso)", date: Sample.day(iso), startTime: start, secondStartTime: second, endTime: end, isGeneralMeeting: false)
}

@MainActor
@Suite("Eventos: «Agendar»")
struct CalendarEntryTests {
    private func detail(_ card: EventCard, now: Date = Sample.now) -> EventDetailViewModel {
        EventDetailViewModel(id: card.id, card: card, repository: FakeEventsRepository(details: []), now: { now })
    }

    @Test func aMultiDayEventGoesFromItsFirstStartToItsLastEnd() throws {
        let entries = detail(card([day("2026-12-18", "18:00", end: "22:00"), day("2026-12-20", "09:00", end: "13:00")])).calendarEntries
        let entry = try #require(entries.first)
        #expect(entries.count == 1)
        #expect(entry.title == "Congreso de matrimonios")
        #expect(entry.location == "Amistad Saltillo · Blvd. Ejemplo 100, Saltillo")
        // En hora de Saltillo, no en la del teléfono.
        #expect(entry.start == Sample.date("2026-12-19T00:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-20T19:00:00Z"))
        #expect(!entry.isAllDay)
    }

    @Test func withoutAnEndItLastsTwoHoursFromTheLastStart() throws {
        let entry = try #require(detail(card([day("2026-12-13", "11:00", second: "13:00")])).calendarEntries.first)
        #expect(entry.start == Sample.date("2026-12-13T17:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-13T21:00:00Z"), "Hasta dos horas después de la segunda reunión")
    }

    @Test func withoutTimesItIsAllDay() throws {
        let entry = try #require(detail(card([day("2026-12-18", nil), day("2026-12-19", nil)])).calendarEntries.first)
        #expect(entry.isAllDay)
        #expect(entry.start == Sample.date("2026-12-18T06:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-20T06:00:00Z"), "Hasta que termina el último día")
    }

    @Test func eachUpcomingSessionIsItsOwnEntry() async throws {
        let model = EventDetailViewModel(id: Event.play.id, repository: FakeEventsRepository(), now: { Sample.date("2026-12-20T01:00:00Z") })
        await model.load()

        let entries = model.calendarEntries
        #expect(entries.map(\.id) == ["se_2"], "La función que ya empezó no se ofrece")
        let entry = try #require(entries.first)
        #expect(entry.start == Sample.date("2026-12-20T02:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-20T04:00:00Z"))
        #expect(entry.location?.hasSuffix("Auditorio A") == true)
        #expect(entry.choice == "Sábado 19 de diciembre, 8:00 p.m.")
    }

    @Test func aCancelledOrPastEventIsNotOffered() {
        #expect(detail(card([day("2026-12-18", "18:00")], status: .cancelled)).calendarEntries.isEmpty)
        #expect(detail(card([day("2026-12-05", "18:00", end: "20:00")])).calendarEntries.isEmpty, "Ya pasó")
    }
}
