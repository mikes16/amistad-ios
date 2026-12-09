import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AmistadAPI
@testable import RegistrationFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

/// Una respuesta escrita a mano: `data` y nada más.
func decode<DTO: Decodable>(_ data: String, as type: DTO.Type) throws -> DTO {
    try GraphQLClient.decode(DTO.self, from: Data("{\"data\": \(data)}".utf8), status: 200)
}

/// Lo que contestó `createRegistration` en el ejemplo `name`.
private func outcome(_ name: String) throws -> RegistrationOutcome {
    try response("CreateRegistration.\(name)", as: CreateRegistrationResponse.self).createRegistration.toDomain()
}

/// Lo que contestó `cancelRegistration` en el ejemplo `name`.
private func cancellation(_ name: String) throws -> CancellationOutcome {
    try response("CancelRegistration.\(name)", as: CancelRegistrationResponse.self).cancelRegistration.toDomain()
}

@Suite("Registro: operaciones y mapeo")
struct RegistrationMappingTests {
    @Test func operationsShipWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.family.bundle) == [
            "CancelRegistration", "CancellationQuote", "ClaimSharedTicket", "CreateRegistration", "Family", "JoinWaitlist",
            "LeaveWaitlist", "MyRegistrations", "PayRegistration", "Registration", "RegistrationQuote", "ShareTicket",
            "SharedTicket", "Ticket", "Tickets", "WaitlistEntries", "WaitlistEvent",
        ])
        #expect(try Operations.payRegistration.document().hasPrefix("mutation PayRegistration("))
        #expect(try Operations.createRegistration.document().hasPrefix("mutation CreateRegistration("))
        #expect(try Operations.cancelRegistration.document().hasPrefix("mutation CancelRegistration("))
        #expect(try Operations.quote.document().hasPrefix("query RegistrationQuote("))
    }

    // MARK: - Familia

    @Test func familyMaps() throws {
        let full = try response("Family.full", as: FamilyResponse.self).toDomain()
        let member = try #require(full.first)
        #expect(member.personId == "familymember_1")
        #expect(member.role == .adult)
        #expect(member.relationship == .child)
        #expect(member.birthDate == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(!member.isMe)

        // Sin familia (`family` nulo) no hay a quién registrar.
        #expect(try response("Family.minimal", as: FamilyResponse.self).toDomain().isEmpty)
    }

    @Test func familyPutsMeFirst() throws {
        let family = try decode("""
        {"me": {"personId": "p_2"}, "family": {"members": [
          {"personId": "p_1", "name": "Luis", "role": "adult", "relationship": "self", "birthDate": null},
          {"personId": "p_2", "name": "Ana", "role": "adult", "relationship": "spouse", "birthDate": null},
          {"personId": "p_3", "name": "Sofía", "role": "teen", "relationship": "cousin", "birthDate": "2018-07-21"}
        ]}}
        """, as: FamilyResponse.self).toDomain()

        #expect(family.map(\.name) == ["Ana", "Luis", "Sofía"])
        #expect(family.map(\.isMe) == [true, false, false])
        #expect(family[1].relationship == .founder)
        #expect(family[2].role == .unknown, "Un valor que la app no conoce")
        #expect(family[2].relationship == .unknown)
    }

    // MARK: - Cotización

    @Test func quoteMaps() throws {
        let full = try response("RegistrationQuote.full", as: QuoteResponse.self).registrationQuote.toDomain()
        let line = try #require(full.lines.first)
        #expect(line.personId == "registrationquoteline_1")
        #expect(line.age == 1 && line.amount == 1)
        #expect(line.tierLabel == "RegistrationQuoteLine.priceTierLabel")
        #expect(line.countsTowardCapacity)
        #expect(full.total == 1 && full.deposit == 1)
        #expect(full.paymentMethods == [.card])
        #expect(full.payLaterAllowed && full.open)
        #expect(full.payBy != nil && full.placesLeft == 1)
        #expect(full.blockedReason == "RegistrationQuote.blockedReason")
        #expect(full.maxPartySize == 1)

        let minimal = try response("RegistrationQuote.minimal", as: QuoteResponse.self).registrationQuote.toDomain()
        #expect(minimal.total == nil)
        #expect(minimal.payBy == nil && minimal.placesLeft == nil)
        #expect(minimal.lines.first?.personId == nil && minimal.lines.first?.age == nil)
        #expect(minimal.paymentOptions.isEmpty, "Sin precio vigente no se ofrece cómo pagar")
        #expect(minimal.blockedReason == nil && minimal.maxPartySize == nil)
    }

    // MARK: - Registros

    @Test func registrationMaps() throws {
        let full = try response("Registration.full", as: RegistrationResponse.self).registration.toDomain()
        #expect(full.id == "registration_1")
        #expect(full.status == .cancelled)
        #expect(full.total == 1 && full.amountPaid == 1 && full.balanceDue == 1)
        #expect(full.payBy != nil)
        #expect(full.paymentMethod == .card)
        #expect(full.attendees.first?.isActive == true)
        #expect(full.attendees.first?.personId == "registrationattendee_1")
        #expect(full.terms.cancelByAttendee && full.terms.payLaterEnabled)
        #expect(full.terms.cancellationSteps == [.init(untilHoursBefore: 1, refundPercent: 1)])
        #expect(full.terms.paymentMethods == [.card])
        #expect(full.terms.payBy != nil && full.terms.depositRefundable && full.terms.keepsPrice)
        #expect(full.tickets.first?.kind == .pass)
        #expect(full.tickets.first?.sessionStartsAt != nil)
        #expect(full.event.id == "eventsummary_1" && full.event.cancelled)
        #expect(full.event.title.en == "LocalizedText.en")
        #expect(full.sessionId == "registration_1")
        #expect(full.cancelledAt != nil)
        #expect(full.summary.id == full.id && full.summary.tickets == full.tickets)

        let minimal = try response("Registration.minimal", as: RegistrationResponse.self).registration.toDomain()
        #expect(minimal.payBy == nil && minimal.paymentMethod == nil)
        #expect(minimal.attendees.first?.personId == nil)
        #expect(minimal.terms.payBy == nil)
        #expect(minimal.tickets.first?.sessionStartsAt == nil)
        #expect(minimal.event.title.en == nil)
        #expect(minimal.sessionId == nil && minimal.cancelledAt == nil)
    }

    @Test func myRegistrationsMap() throws {
        let full = try response("MyRegistrations.full", as: MyRegistrationsResponse.self).registrations
        let registration = try #require(full.first?.toDomain())
        #expect(registration.id == "registration_1")
        #expect(registration.status == .cancelled)
        #expect(registration.balanceDue == 1)
        #expect(registration.event.startsOn == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(registration.tickets.first?.code == "Ticket.code")
        #expect(registration.payBy == Sample.date("2026-12-13T17:00:00Z"))
        #expect(registration.sessionId == "registration_1")
        #expect(registration.attendees == [MyRegistration.Attendee(personId: "registrationattendee_1", isActive: true)])

        let minimal = try #require(try response("MyRegistrations.minimal", as: MyRegistrationsResponse.self).registrations.first?.toDomain())
        #expect(minimal.tickets.first?.sessionStartsAt == nil)
        #expect(minimal.payBy == nil && minimal.sessionId == nil)
        #expect(minimal.attendees.map(\.personId) == [nil], "Un registro sin cuenta no tiene persona")
    }

    @Test func theCardPaymentAndTheHoldMap() throws {
        guard case .registered(let full) = try outcome("Registration.full") else {
            Issue.record("Debía ser el registro")
            return
        }
        #expect(full.holdExpiresAt == Sample.date("2026-12-13T17:00:00Z"))
        #expect(full.payment == RegistrationDetails.Payment(
            id: "payment_1", status: .cancelled, amount: 1, isDeposit: true,
            clientSecret: "Payment.clientSecret", failureReason: "Payment.failureReason"
        ))
        guard case .registered(let minimal) = try outcome("Registration.minimal") else {
            Issue.record("Debía ser el registro")
            return
        }
        #expect(minimal.holdExpiresAt == nil && minimal.payment == nil)

        let mine = try response("MyRegistrations.full", as: MyRegistrationsResponse.self).registrations
        #expect(mine.first?.toDomain().holdExpiresAt == Sample.date("2026-12-13T17:00:00Z"))
    }

    // MARK: - payRegistration: cada respuesta de la unión

    @Test func everyPayResultMaps() throws {
        func pay(_ name: String) throws -> PayOutcome {
            try response("PayRegistration.\(name)", as: PayRegistrationResponse.self).payRegistration.toDomain()
        }
        guard case .registration(let registration) = try pay("Registration.full") else {
            Issue.record("Debía ser el registro")
            return
        }
        #expect(registration.payment?.id == "payment_1")
        #expect(try pay("HoldExpired.full") == .holdExpired(message: "HoldExpired.message"))
        #expect(try pay("PaymentFailed.full") == .paymentFailed(declineCode: "PaymentFailed.declineCode", message: "PaymentFailed.message"))
        #expect(try pay("PaymentFailed.minimal") == .paymentFailed(declineCode: nil, message: "PaymentFailed.message"))
        #expect(try pay("PaymentMethodNotAllowed.full") == .paymentMethodNotAllowed)
        #expect(try pay("PriceChanged.full") == .priceChanged(newTotal: 1, newBalanceDue: 1))
        #expect(try pay("PriceChanged.minimal") == .priceChanged(newTotal: 1, newBalanceDue: nil), "Donde no aplica, null")

        let unknown = #"{"payRegistration":{"__typename":"AlgoNuevo","code":"x"}}"#
        #expect(throws: APIError.self) {
            try decode(unknown, as: PayRegistrationResponse.self).payRegistration.toDomain()
        }
    }

    // MARK: - createRegistration: cada respuesta de la unión

    @Test func registeredMaps() throws {
        guard case .registered(let full) = try outcome("Registration.full"),
              case .registered(let minimal) = try outcome("Registration.minimal") else {
            Issue.record("Debía ser el registro")
            return
        }
        #expect(full.id == "registration_1")
        #expect(full.paymentMethod == .card)
        #expect(minimal.paymentMethod == nil)
    }

    @Test func everyRefusalMaps() throws {
        #expect(try outcome("AlreadyRegistered.full")
            == .alreadyRegistered(personId: "AlreadyRegistered.personId", registrationId: "AlreadyRegistered.registrationId"))
        #expect(try outcome("AlreadyRegistered.minimal") == .alreadyRegistered(personId: nil, registrationId: nil))
        #expect(try outcome("EventFull.full") == .eventFull(waitlistAvailable: true))
        #expect(try outcome("EventFull.minimal") == .eventFull(waitlistAvailable: true))
        let opens = try #require(APIDate.parse("2026-12-13T11:00:00-06:00"))
        #expect(try outcome("EventNotOpen.full") == .notOpen(opensAt: opens, closesAt: opens, message: "EventNotOpen.message"))
        #expect(try outcome("EventNotOpen.minimal") == .notOpen(opensAt: nil, closesAt: nil, message: "EventNotOpen.message"))
        #expect(try outcome("HoldExpired.full") == .holdExpired)
        #expect(try outcome("HoldExpired.minimal") == .holdExpired)
        #expect(try outcome("PartyTooLarge.full") == .partyTooLarge(maxPartySize: 1))
        #expect(try outcome("PartyTooLarge.minimal") == .partyTooLarge(maxPartySize: 1))
        #expect(try outcome("PaymentMethodNotAllowed.full") == .paymentMethodNotAllowed(allowed: [.card], payLaterAllowed: true))
        #expect(try outcome("PaymentMethodNotAllowed.minimal") == .paymentMethodNotAllowed(allowed: [.card], payLaterAllowed: true))
        #expect(try outcome("PriceChanged.full") == .priceChanged(newTotal: 1))
        #expect(try outcome("PriceChanged.minimal") == .priceChanged(newTotal: 1))
    }

    @Test func anUnknownResultIsAnError() throws {
        let unknown = try decode(
            #"{"createRegistration": {"__typename": "SomethingNew", "code": "x"}}"#,
            as: CreateRegistrationResponse.self
        )
        #expect(throws: APIError.self) { try unknown.createRegistration.toDomain() }

        let unknownCancel = try decode(
            #"{"cancelRegistration": {"__typename": "SomethingNew"}}"#,
            as: CancelRegistrationResponse.self
        )
        #expect(throws: APIError.self) { try unknownCancel.cancelRegistration.toDomain() }
    }

    // MARK: - Cancelar

    @Test func cancellationQuoteMaps() throws {
        let allowed = try response("CancellationQuote.full", as: CancellationQuoteResponse.self).cancellationQuote.toDomain()
        #expect(allowed == CancellationQuote(allowed: true, refusal: nil, refund: 1, refundPercent: 1))
        let minimal = try response("CancellationQuote.minimal", as: CancellationQuoteResponse.self).cancellationQuote.toDomain()
        #expect(minimal.refusal == nil)

        let refused = try decode(
            #"{"cancellationQuote": {"allowed": false, "reason": "too_late", "refund": 0, "refundPercent": 0}}"#,
            as: CancellationQuoteResponse.self
        ).cancellationQuote.toDomain()
        #expect(refused.refusal == .tooLate)
    }

    @Test func bothCancellationResultsMap() throws {
        guard case .cancelled(let refund, let registration) = try cancellation("RegistrationCancellation.full") else {
            Issue.record("Debía ser la cancelación")
            return
        }
        #expect(refund == 1)
        #expect(registration.id == "registration_1")
        guard case .cancelled = try cancellation("RegistrationCancellation.minimal") else {
            Issue.record("Debía ser la cancelación")
            return
        }

        // El ejemplo trae un motivo que la app no conoce.
        #expect(try cancellation("CancellationNotAllowed.full") == .notAllowed(.unknown))
        #expect(try cancellation("CancellationNotAllowed.minimal") == .notAllowed(.unknown))
        for (reason, refusal) in [
            ("no_rules", CancellationRefusal.noRules), ("too_late", .tooLate), ("started", .started),
            ("not_active", .notActive),
        ] {
            let answer = try decode(
                #"{"cancelRegistration": {"__typename": "CancellationNotAllowed", "code": "x", "reason": "\#(reason)"}}"#,
                as: CancelRegistrationResponse.self
            )
            #expect(try answer.cancelRegistration.toDomain() == .notAllowed(refusal))
        }
    }
}

/// Respuestas reales del backend local para lo que cambió en el 9a: un congreso gratuito con «Bebés» que no ocupan
/// lugar y hasta 3 personas por registro; un registro donde alguien ya entró.
@MainActor
@Suite("Registro: respuestas reales del paso 9a")
struct RealRegistrationResponsesTests {
    private func real<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
        try response("Real/\(name)", as: type)
    }

    @Test func aQuoteWithOnlySomeoneWhoTakesNoPlaceIsBlocked() throws {
        let quote = try real("RegistrationQuote.solo-quien-no-ocupa-lugar", as: QuoteResponse.self).registrationQuote.toDomain()
        #expect(quote.blockedReason == "Agrega al menos a una persona que ocupe lugar.")
        #expect(quote.maxPartySize == 3)
        #expect(quote.lines.map(\.countsTowardCapacity) == [false])
        let content = QuoteContent(quote, cardAvailable: false)
        #expect(content.notice == "Agrega al menos a una persona que ocupe lugar.")
    }

    @Test func aQuoteThatCanBeConfirmedSaysTheMaximum() throws {
        let quote = try real("RegistrationQuote.con-maximo", as: QuoteResponse.self).registrationQuote.toDomain()
        #expect(quote.blockedReason == nil)
        #expect(quote.maxPartySize == 3)
        #expect(QuoteContent(quote, cardAvailable: false).notice == nil)
    }

    @Test func someoneAlreadyInCannotBeCancelledFromTheApp() throws {
        let quote = try real("CancellationQuote.ya-entro", as: CancellationQuoteResponse.self).cancellationQuote.toDomain()
        #expect(!quote.allowed)
        #expect(quote.refusal == .checkedIn)
        let outcome = try real("CancelRegistration.ya-entro", as: CancelRegistrationResponse.self).cancelRegistration.toDomain()
        #expect(outcome == .notAllowed(.checkedIn))
        #expect(RegistrationDetailViewModel.text(for: .checkedIn) == "Ya se marcó la entrada de este registro: ya no se puede cancelar.")
    }
}
