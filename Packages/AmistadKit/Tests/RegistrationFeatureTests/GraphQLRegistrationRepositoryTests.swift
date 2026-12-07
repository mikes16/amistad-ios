import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

private let key = UUID(uuidString: "6F1B2C3D-0000-4000-8000-000000000001")!

/// Lo que se manda para registrar a dos personas a la función `se_1`.
private func request(_ payment: RegistrationPayment) -> RegistrationRequest {
    RegistrationRequest(
        quote: QuoteRequest(eventId: "ev_5", sessionId: "se_1", personIds: ["p_1", "p_3"]),
        expectedTotal: 25000,
        payment: payment
    )
}

@Suite("Registro: repositorio real")
struct GraphQLRegistrationRepositoryTests {
    @Test func familyHasNoVariables() async throws {
        let api = RecordingAPI(responding: try sample("Family.full"))
        let family = try await RegistrationFeature.liveRepository(api: api.client).family()

        let sent = try #require(api.requests.first)
        #expect(sent.operationName == "Family")
        #expect(sent.query == (try Operations.family.document()))
        #expect(sent.variables.isEmpty)
        #expect(family.count == 1)
    }

    @Test func quoteSendsTheEventTheSessionAndThePeople() async throws {
        let api = RecordingAPI(responding: try sample("RegistrationQuote.full"))
        let repository = RegistrationFeature.liveRepository(api: api.client)

        let quote = try await repository.quote(QuoteRequest(eventId: "ev_5", sessionId: "se_1", personIds: ["p_1", "p_3"]))
        _ = try await repository.quote(QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1"]))

        #expect(api.requests.map(\.operationName) == ["RegistrationQuote", "RegistrationQuote"])
        #expect(api.requests[0].query == (try Operations.quote.document()))
        #expect(api.requests[0].variables == ["input": .object([
            "eventId": .string("ev_5"),
            "sessionId": .string("se_1"),
            "attendees": .array([.object(["personId": .string("p_1")]), .object(["personId": .string("p_3")])]),
        ])])
        #expect(api.requests[1].variables == ["input": .object([
            "eventId": .string("ev_2"),
            "attendees": .array([.object(["personId": .string("p_1")])]),
        ])])
        #expect(api.requests[0].header("Idempotency-Key") == nil, "Cotizar no aparta nada")
        #expect(quote.total == 1)
    }

    @Test func registerSendsTheKeyAndHowItIsPaid() async throws {
        let api = RecordingAPI(responding: try sample("CreateRegistration.Registration.full"))
        let repository = RegistrationFeature.liveRepository(api: api.client)

        let outcome = try await repository.register(request(.free), idempotencyKey: key)
        _ = try await repository.register(request(.payLater(.cash)), idempotencyKey: key)
        _ = try await repository.register(request(.card), idempotencyKey: key)
        _ = try await repository.register(request(.depositByCard(.terminal)), idempotencyKey: key)

        let sent = api.requests
        #expect(sent.map(\.operationName) == Array(repeating: "CreateRegistration", count: 4))
        #expect(sent[0].query == (try Operations.createRegistration.document()))
        #expect(sent.allSatisfy { $0.header("Idempotency-Key") == "6f1b2c3d-0000-4000-8000-000000000001" })
        let base: [String: JSONValue] = [
            "eventId": .string("ev_5"),
            "sessionId": .string("se_1"),
            "attendees": .array([.object(["personId": .string("p_1")]), .object(["personId": .string("p_3")])]),
            "expectedTotal": .int(25000),
        ]
        // Gratis: ni apartar ni forma de pago.
        #expect(sent[0].variables == ["input": .object(base)])
        #expect(sent[1].variables == ["input": .object(base.merging([
            "payLater": .bool(true), "paymentMethod": .string("cash"),
        ]) { $1 })])
        #expect(sent[2].variables == ["input": .object(base.merging([
            "payLater": .bool(false), "paymentMethod": .string("card"),
        ]) { $1 })])
        // Con anticipo: se aparta con la forma en que se pagará el resto; el anticipo va con tarjeta.
        #expect(sent[3].variables == ["input": .object(base.merging([
            "payLater": .bool(true), "paymentMethod": .string("terminal"),
        ]) { $1 })])
        guard case .registered(let registration) = outcome else {
            Issue.record("Debía ser el registro")
            return
        }
        #expect(registration.id == "registration_1")
    }

    @Test func registerReadsARefusal() async throws {
        let api = RecordingAPI(responding: try sample("CreateRegistration.PriceChanged.full"))
        let outcome = try await RegistrationFeature.liveRepository(api: api.client).register(request(.free), idempotencyKey: key)
        #expect(outcome == .priceChanged(newTotal: 1))
    }

    @Test func myRegistrationsByScope() async throws {
        let api = RecordingAPI(responding: try sample("MyRegistrations.full"))
        let repository = RegistrationFeature.liveMyRegistrationsRepository(api: api.client)

        let upcoming = try await repository.registrations(.upcoming)
        _ = try await repository.registrations(.past)

        #expect(api.requests.map(\.operationName) == ["MyRegistrations", "MyRegistrations"])
        #expect(api.requests[0].query == (try Operations.myRegistrations.document()))
        #expect(api.requests.map(\.variables) == [["scope": .string("upcoming")], ["scope": .string("past")]])
        #expect(upcoming.map(\.id) == ["registration_1"])
    }

    @Test func oneRegistration() async throws {
        let api = RecordingAPI(responding: try sample("Registration.full"))
        let registration = try await RegistrationFeature.liveMyRegistrationsRepository(api: api.client).registration(id: "r_9")

        let sent = try #require(api.requests.first)
        #expect(sent.operationName == "Registration")
        #expect(sent.query == (try Operations.registration.document()))
        #expect(sent.variables == ["id": .string("r_9")])
        #expect(registration.id == "registration_1")
    }

    @Test func cancellationQuoteAndCancel() async throws {
        let quoteAnswer = try sample("CancellationQuote.full")
        let cancelAnswer = try sample("CancelRegistration.CancellationNotAllowed.full")
        let api = RecordingAPI { $0.operationName == "CancellationQuote" ? quoteAnswer : cancelAnswer }
        let repository = RegistrationFeature.liveMyRegistrationsRepository(api: api.client)

        let quote = try await repository.cancellationQuote(for: "r_9")
        let outcome = try await repository.cancel("r_9", idempotencyKey: key)

        let sent = api.requests
        #expect(sent.map(\.operationName) == ["CancellationQuote", "CancelRegistration"])
        #expect(sent[0].query == (try Operations.cancellationQuote.document()))
        #expect(sent[1].query == (try Operations.cancelRegistration.document()))
        #expect(sent.map(\.variables) == [["registrationId": .string("r_9")], ["registrationId": .string("r_9")]])
        #expect(sent[0].header("Idempotency-Key") == nil)
        #expect(sent[1].header("Idempotency-Key") == "6f1b2c3d-0000-4000-8000-000000000001")
        #expect(quote.allowed)
        #expect(outcome == .notAllowed(.unknown))
    }

    @Test func paySendsTheBalanceSeenAndTheKey() async throws {
        let api = RecordingAPI(responding: try sample("PayRegistration.Registration.full"))
        let repository = RegistrationFeature.liveMyRegistrationsRepository(api: api.client)

        let outcome = try await repository.pay(PayRequest(registrationId: "r_9", expectedBalanceDue: 25000), idempotencyKey: key)

        let sent = try #require(api.requests.first)
        #expect(sent.operationName == "PayRegistration")
        #expect(sent.query == (try Operations.payRegistration.document()))
        #expect(sent.variables == ["input": .object([
            "registrationId": .string("r_9"),
            "expectedBalanceDue": .int(25000),
        ])])
        #expect(sent.header("Idempotency-Key") == "6f1b2c3d-0000-4000-8000-000000000001")
        guard case .registration(let registration) = outcome else {
            Issue.record("Debía contestar el registro")
            return
        }
        #expect(registration.payment?.clientSecret == "Payment.clientSecret")
    }
}
