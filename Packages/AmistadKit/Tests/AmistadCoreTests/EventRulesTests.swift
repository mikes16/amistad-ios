import Foundation
import Testing
@testable import AmistadCore

@Suite("Dinero, cupo y precios de un evento")
struct EventRulesTests {
    @Test func timesAreWrittenTheSameEverywhere() {
        // Fijos, sin depender de la versión de ICU: «6:00 p.m.», nunca «6:00 p. m.».
        #expect(Fmt.time(Sample.date("2026-12-20T00:00:00Z")) == "6:00 p.m.")
        #expect(Fmt.time(Sample.date("2026-12-16T06:00:00Z")) == "12:00 a.m.")
        #expect(Fmt.dayAndTime(Sample.date("2026-12-20T00:00:00Z")) == "Sábado 19 de diciembre, 6:00 p.m.")
    }

    @Test func moneyInPesos() {
        #expect(Fmt.money(0) == "$0")
        #expect(Fmt.money(5000) == "$50")
        #expect(Fmt.money(4950) == "$49.50")
        #expect(Fmt.money(125_000) == "$1,250")
        #expect(Fmt.money(123_456_789) == "$1,234,567.89")
        #expect(Fmt.money(-2505) == "-$25.05")
    }

    @Test func timeLeftOnAHold() {
        let until = Sample.now.addingTimeInterval(12 * 60 + 30)
        #expect(Fmt.timeLeft(until: until, now: Sample.now) == "quedan 12 min")
        #expect(Fmt.timeLeft(until: Sample.now.addingTimeInterval(90), now: Sample.now) == "queda 1 min")
        #expect(Fmt.timeLeft(until: Sample.now.addingTimeInterval(59), now: Sample.now) == "queda menos de 1 min")
        #expect(Fmt.timeLeft(until: Sample.now.addingTimeInterval(65 * 60), now: Sample.now) == "quedan 1 h 5 min")
        #expect(Fmt.timeLeft(until: Sample.now, now: Sample.now) == nil, "Ya pasó")
    }

    @Test func whatAPendingRegistrationOwes() {
        func pending(payBy: Date? = nil, hold: Date? = nil, status: RegistrationStatus = .pendingPayment) -> MyRegistration {
            MyRegistration(id: "r", status: status, balanceDue: 25000, event: MyRegistration.samples[0].event, tickets: [],
                           payBy: payBy, holdExpiresAt: hold)
        }
        let later = Sample.now.addingTimeInterval(600)
        let before = Sample.now.addingTimeInterval(-600)
        #expect(pending(hold: later).paymentDue(at: Sample.now) == .cardHold(until: later))
        #expect(pending(hold: before).paymentDue(at: Sample.now) == .cardHoldExpired)
        // Un apartado con anticipo: mientras se paga el anticipo manda el reloj; después, la fecha límite.
        #expect(pending(payBy: later, hold: later).paymentDue(at: Sample.now) == .cardHold(until: later))
        #expect(pending(payBy: later).paymentDue(at: Sample.now) == .payBy(later))
        #expect(pending(payBy: before).paymentDue(at: Sample.now) == .payByPassed)
        #expect(pending().paymentDue(at: Sample.now) == .unpaid)
        #expect(pending(hold: later, status: .confirmed).paymentDue(at: Sample.now) == nil)
    }

    @Test func placesAndPeople() {
        #expect(Fmt.placesLeft(1) == "Queda 1 lugar")
        #expect(Fmt.placesLeft(8) == "Quedan 8 lugares")
        #expect(Fmt.people(1) == "1 persona")
        #expect(Fmt.people(3) == "3 personas")
    }

    @Test func hoursOfADay() throws {
        let allDay = EventDay(id: "d", date: Sample.day("2026-12-13"), startTime: nil, secondStartTime: nil, endTime: nil, isGeneralMeeting: false)
        #expect(Fmt.hours(of: allDay) == "Todo el día")
        let evening = EventCard.samples[1].days[0]
        let start = try #require(Fmt.time(clock: "18:00"))
        let end = try #require(Fmt.time(clock: "22:00"))
        #expect(Fmt.hours(of: evening) == "\(start) a \(end)")
        // Con dos horarios no hay «a»: son dos reuniones.
        #expect(Fmt.hours(of: EventCard.samples[0].days[0]) == Fmt.times(of: EventCard.samples[0].days[0]))
    }

    @Test func availability() {
        #expect(Availability(available: nil) == .open)
        #expect(Availability(available: 0) == .full)
        #expect(Availability(available: -1) == .full)
        #expect(Availability(available: 1) == .few(1))
        #expect(Availability(available: Availability.fewPlaces) == .few(Availability.fewPlaces))
        #expect(Availability(available: Availability.fewPlaces + 1) == .open)
        let cancelled = EventSession(id: "s", title: nil, room: nil, startsAt: Sample.now, endsAt: nil, dayId: nil,
                                     capacity: 10, available: 5, isCancelled: true)
        #expect(cancelled.availability == .cancelled)
    }

    @Test func upcomingSessions() {
        #expect(Event.play.upcomingSessions(now: Sample.now).map(\.id) == ["se_1", "se_2"])
        #expect(Event.play.upcomingSessions(now: Sample.date("2026-12-20T01:00:00Z")).map(\.id) == ["se_2"])
        // Una función cancelada no se ofrece, aunque todavía no empiece.
        let cancelled = EventSession(id: "se_x", title: nil, room: nil, startsAt: Sample.date("2026-12-21T00:00:00Z"),
                                     endsAt: nil, dayId: nil, capacity: 10, available: 10, isCancelled: true)
        let event = Event(card: Event.play.card, description: nil, agenda: [], guests: [],
                          sessions: Event.play.sessions + [cancelled], rules: Event.play.rules)
        #expect(event.upcomingSessions(now: Sample.now).map(\.id) == ["se_1", "se_2"])
    }

    @Test func theCurrentPriceIsTheAdultOneOnline() {
        func tier(_ id: String, current: Bool = true, kind: PriceTierKind = .regular, channel: PriceChannel = .any) -> PriceTier {
            PriceTier(id: id, label: LocalizedText(es: id), amount: 100, current: current, kind: kind, channel: channel,
                      ageMin: nil, ageMax: nil)
        }
        let pricing = PricingRules(badge: nil, tiers: [
            tier("old", current: false),
            tier("door", channel: .boxOffice),
            tier("kids", kind: .child),
            tier("adults"),
        ])
        #expect(pricing.currentTier?.id == "adults")
        #expect(PricingRules(badge: nil, tiers: [tier("kids", kind: .child)]).currentTier?.id == "kids")
        #expect(PricingRules(badge: nil, tiers: [tier("door", channel: .boxOffice)]).currentTier == nil)
    }

    @Test func unknownValuesFromTheAPI() {
        #expect(PaymentMethod(apiValue: "crypto") == .unknown)
        #expect(EventBlock(apiValue: "gallery") == .unknown)
        #expect(PriceChannel(apiValue: "box_office") == .boxOffice)
        #expect(DepositType(apiValue: "percent") == .percent)
    }
}
