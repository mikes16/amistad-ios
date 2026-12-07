import AmistadAPI
import AmistadCore
import Foundation

/// El registro y mis registros contra la API de GraphQL.
struct GraphQLRegistrationRepository: RegistrationRepository, MyRegistrationsRepository {
    let api: GraphQLClient

    func family() async throws -> [FamilyMember] {
        try await api.perform(Operations.family).toDomain()
    }

    func quote(_ request: QuoteRequest) async throws -> RegistrationQuote {
        let response = try await api.perform(Operations.quote, variables: ["input": .object(Self.input(request))])
        return response.registrationQuote.toDomain()
    }

    func register(_ request: RegistrationRequest, idempotencyKey: UUID) async throws -> RegistrationOutcome {
        var input = Self.input(request.quote)
        input["expectedTotal"] = .int(request.expectedTotal)
        switch request.payment {
        case .free:
            break
        case .payLater(let method), .depositByCard(let method):
            input["payLater"] = .bool(true)
            input["paymentMethod"] = .string(method.rawValue)
        case .card:
            input["payLater"] = .bool(false)
            input["paymentMethod"] = .string(PaymentMethod.card.rawValue)
        }
        if let waitlistEntryId = request.waitlistEntryId {
            input["waitlistEntryId"] = .string(waitlistEntryId)
        }
        let response = try await api.perform(
            Operations.createRegistration,
            variables: ["input": .object(input)],
            idempotencyKey: idempotencyKey
        )
        return try response.createRegistration.toDomain()
    }

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await api.perform(Operations.myRegistrations, variables: ["scope": .string(scope.rawValue)])
            .registrations.map { $0.toDomain() }
    }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        try await api.perform(Operations.registration, variables: ["id": .string(id)]).registration.toDomain()
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        try await api.perform(Operations.cancellationQuote, variables: ["registrationId": .string(id)])
            .cancellationQuote.toDomain()
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        let response = try await api.perform(
            Operations.cancelRegistration,
            variables: ["registrationId": .string(id)],
            idempotencyKey: idempotencyKey
        )
        return try response.cancelRegistration.toDomain()
    }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        let response = try await api.perform(
            Operations.payRegistration,
            variables: ["input": .object([
                "registrationId": .string(request.registrationId),
                "expectedBalanceDue": .int(request.expectedBalanceDue),
            ])],
            idempotencyKey: idempotencyKey
        )
        return try response.payRegistration.toDomain()
    }

    /// El evento, la función y las personas, como los piden la cotización y el registro.
    private static func input(_ request: QuoteRequest) -> [String: JSONValue] {
        var input: [String: JSONValue] = [
            "eventId": .string(request.eventId),
            "attendees": .array(request.personIds.map { .object(["personId": .string($0)]) }),
        ]
        if let sessionId = request.sessionId {
            input["sessionId"] = .string(sessionId)
        }
        return input
    }
}

/// Las operaciones del registro. Su texto vive en `Data/Operations`.
enum Operations {
    static let family = GraphQLOperation<FamilyResponse>("Family", bundle: .module)
    static let quote = GraphQLOperation<QuoteResponse>("RegistrationQuote", bundle: .module)
    static let createRegistration = GraphQLOperation<CreateRegistrationResponse>("CreateRegistration", bundle: .module)
    static let myRegistrations = GraphQLOperation<MyRegistrationsResponse>("MyRegistrations", bundle: .module)
    static let registration = GraphQLOperation<RegistrationResponse>("Registration", bundle: .module)
    static let cancellationQuote = GraphQLOperation<CancellationQuoteResponse>("CancellationQuote", bundle: .module)
    static let cancelRegistration = GraphQLOperation<CancelRegistrationResponse>("CancelRegistration", bundle: .module)
    static let payRegistration = GraphQLOperation<PayRegistrationResponse>("PayRegistration", bundle: .module)
}
