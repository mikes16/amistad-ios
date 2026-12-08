@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Las respuestas de ejemplo de taquilla, totales y equipo (`Responses/`, del schema de la API) y lo que se manda.
@Suite("Servidores: taquilla, totales y equipo en la API")
struct BoxOfficeDataTests {
    func decode<Response: Decodable>(_ type: Response.Type, _ name: String) throws -> Response {
        try GraphQLClient.decode(type, from: sample(name), status: 200)
    }

    static let refusals = ["AlreadyRegistered", "EventFull", "EventNotOpen", "PartyTooLarge", "PaymentMethodNotAllowed", "PriceChanged"]

    @Test func everyQuoteAnswerIsUnderstood() throws {
        for size in ["full", "minimal"] {
            let quote = try decode(StaffBoxOfficeQuoteResponse.self, "StaffBoxOfficeQuote.StaffBoxOfficeQuote.\(size)").toDomain()
            guard case .quote(let value) = quote else {
                Issue.record("No es una cotización: \(quote)")
                continue
            }
            #expect(value.lines.count == 1)
            #expect(value.methods.count == 1)
            #expect((value.placesLeft == nil) == (size == "minimal"))
            #expect((value.lines[0].priceLabel == nil) == (size == "minimal"))
            for refusal in Self.refusals {
                let outcome = try decode(StaffBoxOfficeQuoteResponse.self, "StaffBoxOfficeQuote.\(refusal).\(size)").toDomain()
                guard case .refused = outcome else {
                    Issue.record("\(refusal) no es un rechazo")
                    continue
                }
            }
        }
        let full = try decode(StaffBoxOfficeQuoteResponse.self, "StaffBoxOfficeQuote.PriceChanged.full").toDomain()
        #expect(full == .refused(.priceChanged(newTotalCents: 1)))
        #expect(try decode(StaffBoxOfficeQuoteResponse.self, "StaffBoxOfficeQuote.PartyTooLarge.full").toDomain() == .refused(.partyTooLarge(maxPartySize: 1)))
        #expect(try decode(StaffBoxOfficeQuoteResponse.self, "StaffBoxOfficeQuote.AlreadyRegistered.minimal").toDomain() == .refused(.alreadyRegistered(registrationId: nil)))
    }

    @Test func everySaleAnswerIsUnderstood() throws {
        let full = try decode(StaffBoxOfficeSaleResponse.self, "StaffBoxOfficeSale.StaffBoxOfficeSold.full").toDomain()
        guard case .sold(let sale) = full else {
            Issue.record("No es una venta")
            return
        }
        #expect(sale.payment != nil)
        #expect(sale.tickets.first?.code == "StaffSoldTicket.code")
        #expect(sale.registration.attendees.count == 1)
        let minimal = try decode(StaffBoxOfficeSaleResponse.self, "StaffBoxOfficeSale.StaffBoxOfficeSold.minimal").toDomain()
        guard case .sold(let free) = minimal else {
            Issue.record("No es una venta")
            return
        }
        #expect(free.payment == nil, "Sin costo: sin pago")
        for size in ["full", "minimal"] {
            for refusal in Self.refusals {
                guard case .refused = try decode(StaffBoxOfficeSaleResponse.self, "StaffBoxOfficeSale.\(refusal).\(size)").toDomain() else {
                    Issue.record("\(refusal) no es un rechazo")
                    continue
                }
            }
        }
    }

    @Test func everyPaymentAnswerIsUnderstood() throws {
        for size in ["full", "minimal"] {
            guard case .recorded(let recorded) = try decode(StaffRecordPaymentResponse.self, "StaffRecordPayment.StaffPaymentRecorded.\(size)").toDomain() else {
                Issue.record("No es un pago")
                continue
            }
            #expect((recorded.payment.reference == nil) == (size == "minimal"))
            guard case .refused(let refusal) = try decode(StaffRecordPaymentResponse.self, "StaffRecordPayment.PaymentNotAccepted.\(size)").toDomain() else {
                Issue.record("No es un rechazo")
                continue
            }
            #expect(refusal.reason != .unknown)
        }
        for reason in ["not_payable", "nothing_due", "amount_too_large", "partial_not_allowed", "no_room"] {
            #expect(PaymentRefusal.Reason(apiValue: reason).rawValue == reason)
        }
        #expect(PaymentRefusal.Reason(apiValue: "otro") == .unknown)
    }

    @Test func theTotalsAndTheTeamAreUnderstood() throws {
        for size in ["full", "minimal"] {
            let totals = try decode(StaffTotalsResponse.self, "StaffTotals.\(size)").toDomain()
            #expect(totals.rows.count == 1)
            #expect(totals.total.payments.count == 1)
            let team = try decode(StaffPermissionsResponse.self, "StaffPermissions.\(size)").staffPermissions.map { $0.toDomain() }
            #expect(team.first?.grants.count == 1)
            #expect((team.first?.grants.first?.expiresAt == nil) == (size == "minimal"))
            let saved = try decode(StaffSetPermissionsResponse.self, "StaffSetPermissions.\(size)").staffSetPermissions.toDomain()
            #expect(saved.grants.count == 1)
        }
    }

    @Test func aQuoteAndASaleSendThePeopleByNameTheExpectedTotalAndTheKey() async throws {
        let api = RecordingAPI(responding: try sample("StaffBoxOfficeSale.StaffBoxOfficeSold.full"))
        let repository = StaffFeature.liveRepository(api: api.client)
        let request = BoxOfficeRequest(eventId: "ev_1", sessionId: "se_1", people: [
            WalkIn(name: "Karla Ibarra", phone: "8112345678"),
            WalkIn(name: "Sofía Ibarra", birthDate: CalendarDay(year: 2018, month: 3, day: 9)),
        ])
        let key = UUID(uuidString: "5E5B0C3A-1111-4222-8333-944455556666")!
        _ = try await repository.sell(request, expectedTotalCents: 70000, payment: DoorPaymentInput(method: .terminal, reference: "A-123"), idempotencyKey: key)
        let sale = try #require(api.requests.last)
        #expect(sale.operationName == "StaffBoxOfficeSale")
        #expect(sale.header("Idempotency-Key") == "5e5b0c3a-1111-4222-8333-944455556666")
        #expect(sale.variables == ["input": .object([
            "eventId": .string("ev_1"),
            "sessionId": .string("se_1"),
            "attendees": .array([
                .object(["name": .string("Karla Ibarra"), "phone": .string("8112345678")]),
                .object(["name": .string("Sofía Ibarra"), "birthDate": .string("2018-03-09")]),
            ]),
            "expectedTotal": .int(70000),
            "payment": .object(["method": .string("terminal"), "reference": .string("A-123")]),
        ])])

        let quoteAPI = RecordingAPI(responding: try sample("StaffBoxOfficeQuote.StaffBoxOfficeQuote.full"))
        _ = try await StaffFeature.liveRepository(api: quoteAPI.client).quote(
            BoxOfficeRequest(eventId: "ev_1", sessionId: nil, people: [WalkIn(name: "Karla Ibarra")]), expectedTotalCents: nil
        )
        let quote = try #require(quoteAPI.requests.last)
        #expect(quote.header("Idempotency-Key") == nil, "Cotizar no cobra: sin llave")
        #expect(quote.variables == ["input": .object([
            "eventId": .string("ev_1"),
            "attendees": .array([.object(["name": .string("Karla Ibarra")])]),
        ])])
    }

    @Test func aPaymentSendsTheAmountTheMethodAndTheKey() async throws {
        let api = RecordingAPI(responding: try sample("StaffRecordPayment.StaffPaymentRecorded.full"))
        let key = UUID()
        _ = try await StaffFeature.liveRepository(api: api.client).recordPayment(
            PaymentRequest(eventId: "ev_1", registrationId: "r_1", amountCents: 25050, payment: DoorPaymentInput(method: .cash, reference: nil)),
            idempotencyKey: key
        )
        let request = try #require(api.requests.last)
        #expect(request.header("Idempotency-Key") == key.uuidString.lowercased())
        #expect(request.variables == ["input": .object([
            "eventId": .string("ev_1"),
            "registrationId": .string("r_1"),
            "amount": .int(25050),
            "method": .string("cash"),
        ])])
    }

    @Test func aRepeatedFolioSaysSoNextToTheFolio() async throws {
        let body = Data("""
        {"errors":[{"message":"Datos inválidos","extensions":{"code":"validation_failed","fields":[{"field":"input.payment.reference","message":"Ese folio ya se registró en otro pago."}]}}]}
        """.utf8)
        let api = RecordingAPI(responding: body)
        do {
            _ = try await StaffFeature.liveRepository(api: api.client).sell(
                BoxOfficeRequest(eventId: "ev_1", sessionId: nil, people: [WalkIn(name: "Karla")]),
                expectedTotalCents: 35000, payment: DoorPaymentInput(method: .terminal, reference: "A-1"), idempotencyKey: UUID()
            )
            Issue.record("Debía fallar")
        } catch let rejected as StaffRejected {
            #expect(rejected.message == "Ese folio ya se registró en otro pago.")
            #expect(rejected.fields == ["input.payment.reference": "Ese folio ya se registró en otro pago."])
        }
    }

    @Test func settingPermissionsSendsTheWholeSet() async throws {
        let api = RecordingAPI(responding: try sample("StaffSetPermissions.full"))
        let expires = Date(timeIntervalSince1970: 1_797_000_000)
        _ = try await StaffFeature.liveRepository(api: api.client).setPermissions(eventId: "ev_1", personId: "p_2", permissions: [
            PermissionInput(permission: .checkin, dayId: nil, sessionId: nil, expiresAt: nil),
            PermissionInput(permission: .boxOffice, dayId: nil, sessionId: "se_1", expiresAt: expires),
        ])
        let request = try #require(api.requests.last)
        #expect(request.operationName == "StaffSetPermissions")
        #expect(request.variables == ["input": .object([
            "eventId": .string("ev_1"),
            "personId": .string("p_2"),
            "permissions": .array([
                .object(["permission": .string("checkin"), "dayId": .null, "sessionId": .null, "expiresAt": .null]),
                .object(["permission": .string("box_office"), "dayId": .null, "sessionId": .string("se_1"), "expiresAt": .string("2026-12-11T14:40:00.000Z")]),
            ]),
        ])])
    }
}
