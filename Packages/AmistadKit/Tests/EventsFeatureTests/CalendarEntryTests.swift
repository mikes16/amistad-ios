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

/// El evento completo de una tarjeta, sin funciones, o con estas.
private func event(_ card: EventCard, sessions: [EventSession] = []) -> Event {
    Event(card: card, description: nil, agenda: [], guests: [], sessions: sessions, rules: Event.retreat.rules)
}

/// El calendario del teléfono, en otra zona.
private func phoneCalendar(_ zone: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

@MainActor
@Suite("Eventos: «Agendar»")
struct CalendarEntryTests {
    /// El detalle ya con el evento completo.
    private func detail(_ card: EventCard, sessions: [EventSession] = [], now: Date = Sample.now) async -> EventDetailViewModel {
        let model = EventDetailViewModel(
            id: card.id,
            card: card,
            repository: FakeEventsRepository(details: [event(card, sessions: sessions)]),
            now: { now }
        )
        await model.load()
        return model
    }

    private func entry(_ days: [EventDay]) async throws -> CalendarEntry {
        let entries = await detail(card(days)).calendarEntries
        #expect(entries.count == 1)
        return try #require(entries.first)
    }

    @Test func aMultiDayEventGoesFromItsFirstStartToItsLastEnd() async throws {
        let entry = try await entry([day("2026-12-18", "18:00", end: "22:00"), day("2026-12-20", "09:00", end: "13:00")])
        #expect(entry.title == "Congreso de matrimonios")
        #expect(entry.location == "Amistad Saltillo · Blvd. Ejemplo 100, Saltillo")
        // En hora de Saltillo, no en la del teléfono.
        #expect(entry.start == Sample.date("2026-12-19T00:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-20T19:00:00Z"))
        #expect(!entry.isAllDay)
        let dates = entry.eventDates(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        #expect(dates.start == entry.start && dates.end == entry.end)
        #expect(dates.timeZone == ChurchTime.timeZone)
    }

    @Test func theDaysAreSortedFirst() async throws {
        let entry = try await entry([day("2026-12-20", "09:00", end: "13:00"), day("2026-12-18", "18:00", end: "22:00")])
        #expect(entry.start == Sample.date("2026-12-19T00:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-20T19:00:00Z"))
    }

    @Test func withoutAnEndItLastsTwoHoursFromTheLastStart() async throws {
        let entry = try await entry([day("2026-12-13", "11:00", second: "13:00")])
        #expect(entry.start == Sample.date("2026-12-13T17:00:00Z"))
        #expect(entry.end == Sample.date("2026-12-13T21:00:00Z"), "Hasta dos horas después de la segunda reunión")
    }

    @Test func anEndBeforeTheStartIsNotUsed() async throws {
        let entry = try await entry([day("2026-12-13", "18:00", end: "17:00")])
        #expect(entry.end == Sample.date("2026-12-14T02:00:00Z"), "Dos horas desde el inicio")
    }

    @Test func withoutTimesItIsWholeDaysEndingOnTheLastDay() async throws {
        let entry = try await entry([day("2026-12-18", nil), day("2026-12-19", nil)])
        #expect(entry.isAllDay)
        #expect(entry.days == Sample.day("2026-12-18") ... Sample.day("2026-12-19"))
        #expect(entry.end == Sample.date("2026-12-20T06:00:00Z"), "Ya pasó cuando termina el último día en Saltillo")

        // Al calendario va sin zona, con los días gregorianos en la zona del teléfono: del 18 al 19 (el fin incluye
        // su día), también con el teléfono en otra zona.
        for zone in ["America/Monterrey", "Asia/Tokyo", "Pacific/Honolulu"] {
            let calendar = phoneCalendar(zone)
            let dates = entry.eventDates(timeZone: calendar.timeZone)
            #expect(dates.timeZone == nil)
            #expect(calendar.dateComponents([.year, .month, .day, .hour], from: dates.start) == DateComponents(year: 2026, month: 12, day: 18, hour: 0), "\(zone)")
            #expect(calendar.dateComponents([.year, .month, .day, .hour], from: dates.end) == DateComponents(year: 2026, month: 12, day: 19, hour: 0), "\(zone)")
        }
    }

    @Test func ifTheFirstOrLastDayHasNoTimeItIsWholeDays() async throws {
        let lastWithout = try await entry([day("2026-12-18", "18:00", end: "22:00"), day("2026-12-19", "09:00"), day("2026-12-20", nil)])
        #expect(lastWithout.days == Sample.day("2026-12-18") ... Sample.day("2026-12-20"), "Tres días, no dos horas del primero")

        let firstWithout = try await entry([day("2026-12-18", nil), day("2026-12-20", "09:00", end: "13:00")])
        #expect(firstWithout.days == Sample.day("2026-12-18") ... Sample.day("2026-12-20"))

        // También si le falta a uno de en medio: se miran todos los días.
        let middleWithout = try await entry([day("2026-12-18", "18:00"), day("2026-12-19", nil), day("2026-12-20", "09:00", end: "13:00")])
        #expect(middleWithout.days == Sample.day("2026-12-18") ... Sample.day("2026-12-20"))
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

    @Test func aSessionEndsWhenItSays() async throws {
        func session(_ id: String, ends: String) -> EventSession {
            EventSession(
                id: id, title: nil, room: nil, startsAt: Sample.date("2026-12-20T02:00:00Z"), endsAt: Sample.date(ends),
                dayId: nil, capacity: nil, available: nil, isCancelled: false
            )
        }
        let model = await detail(Event.play.card, sessions: [session("se_a", ends: "2026-12-20T03:30:00Z"), session("se_b", ends: "2026-12-20T01:00:00Z")])
        let ends = model.calendarEntries.map(\.end)
        #expect(ends == [Sample.date("2026-12-20T03:30:00Z"), Sample.date("2026-12-20T04:00:00Z")], "Un fin antes del inicio no se usa")
    }

    @Test func aCancelledOrPastEventIsNotOffered() async {
        #expect(await detail(card([day("2026-12-18", "18:00")], status: .cancelled)).calendarEntries.isEmpty)
        #expect(await detail(card([day("2026-12-05", "18:00", end: "20:00")])).calendarEntries.isEmpty, "Ya pasó")
        #expect(await detail(card([day("2026-12-11", nil)])).calendarEntries.isEmpty, "Ya pasó el día completo")
    }

    @Test func withoutTheWholeEventItIsNotOfferedYet() async {
        // Una obra cuya lista no dice si tiene funciones: hasta que llega el evento completo no se ofrece.
        let waiting = EventDetailViewModel(id: Event.play.id, card: Event.play.card, repository: FakeEventsRepository(), now: { Sample.now })
        #expect(waiting.calendarEntries.isEmpty)

        let failed = EventDetailViewModel(id: "ev_x", card: card([day("2026-12-18", "18:00")]), repository: FakeEventsRepository(details: []), now: { Sample.now })
        await failed.load()
        #expect(failed.calendarEntries.isEmpty, "Si no llegó, tampoco")
    }

    @Test func daysThatGoBackwardsAreNotOffered() async {
        let base = card([])
        let backwards = EventCard(
            id: base.id, title: base.title, summary: nil, imageUrl: nil,
            startsOn: Sample.day("2026-12-20"), endsOn: Sample.day("2026-12-18"),
            status: .published, type: base.type, category: base.category, location: base.location, days: []
        )
        #expect(await detail(backwards).calendarEntries.isEmpty)
    }
}
