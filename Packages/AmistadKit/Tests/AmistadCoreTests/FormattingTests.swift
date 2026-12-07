import Foundation
import Testing
@testable import AmistadCore

@Suite("Formato de fechas y horas")
struct FormattingTests {
    @Test func countdown() {
        let now = Sample.now
        #expect(Fmt.countdown(to: now.addingTimeInterval(-60), now: now) == nil)
        #expect(Fmt.countdown(to: now.addingTimeInterval(30), now: now) == "Faltan 1 min")
        #expect(Fmt.countdown(to: now.addingTimeInterval(40 * 60), now: now) == "Faltan 40 min")
        #expect(Fmt.countdown(to: now.addingTimeInterval(2 * 3600), now: now) == "Faltan 2 h")
        #expect(Fmt.countdown(to: now.addingTimeInterval(2 * 3600 + 40 * 60), now: now) == "Faltan 2 h 40 min")
        #expect(Fmt.countdown(to: now.addingTimeInterval(25 * 3600), now: now) == "Falta 1 día")
        #expect(Fmt.countdown(to: now.addingTimeInterval(3 * 86400), now: now) == "Faltan 3 días")
    }

    @Test func duration() {
        #expect(Fmt.duration(seconds: 2520) == "42 min")
        #expect(Fmt.duration(seconds: 10) == "1 min")
        #expect(Fmt.duration(seconds: 3600) == "1 h")
        #expect(Fmt.duration(seconds: 3900) == "1 h 5 min")
    }

    @Test func clockTimesAndEventLine() throws {
        #expect(Fmt.time(clock: nil) == nil)
        #expect(Fmt.time(clock: "mañana") == nil)
        let event = EventCard.samples[0]
        let times = try #require(Fmt.times(of: event.days[0]))
        #expect(times.contains(" y "))
        #expect(event.dayLine.hasSuffix(" · Amistad Saltillo"))
        #expect(event.isGeneralMeeting)
        #expect(!EventCard.samples[2].isGeneralMeeting, "Un evento sin días no es reunión general")
    }

    @Test func churchDayOfAnInstant() {
        // 03:30 UTC del 8 de diciembre todavía es 7 de diciembre en Saltillo.
        #expect(CalendarDay(Sample.date("2026-12-08T03:30:00Z")).iso == "2026-12-07")
        #expect(CalendarDay(Sample.now).iso == "2026-12-12")
    }
}
