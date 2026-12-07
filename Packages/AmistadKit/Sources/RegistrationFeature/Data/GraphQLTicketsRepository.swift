import AmistadAPI
import AmistadCore
import Foundation

/// Mis boletos, el pase de Apple Wallet y la lista de espera contra la API.
struct GraphQLTicketsRepository: TicketsRepository, WalletPassRepository, WaitlistRepository {
    let api: GraphQLClient

    // MARK: - Boletos

    func tickets(includePast: Bool) async throws -> [Ticket] {
        try await api.perform(TicketOperations.tickets, variables: ["includePast": .bool(includePast)]).tickets.map { $0.toDomain() }
    }

    func ticket(id: Ticket.ID) async throws -> Ticket {
        try await api.perform(TicketOperations.ticket, variables: ["id": .string(id)]).ticket.toDomain()
    }

    func share(ticketId: Ticket.ID) async throws -> TicketShareLink {
        // Compartir no crea registros ni cobra: la API no pide `Idempotency-Key`.
        try await api.perform(TicketOperations.shareTicket, variables: ["ticketId": .string(ticketId)]).shareTicket.toDomain()
    }

    func sharedTicket(token: String) async throws -> SharedTicket {
        try await api.perform(TicketOperations.sharedTicket, variables: ["token": .string(token)]).sharedTicket.toDomain()
    }

    func claimSharedTicket(token: String) async throws -> Ticket {
        try await api.perform(TicketOperations.claimSharedTicket, variables: ["token": .string(token)])
            .claimSharedTicket.toDomain()
    }

    // MARK: - Apple Wallet

    func applePass(ticketId: Ticket.ID) async throws -> Data {
        let file = try await api.file(at: "files/tickets/\(GraphQLClient.pathSegment(ticketId))/pass.pkpass")
        guard Self.isApplePass(file) else { throw AppError(.failed, code: Self.invalidPass) }
        return file.data
    }

    /// El código del error cuando lo que llegó no es un pase.
    static let invalidPass = "invalid_pass"
    /// Un pase pesa unos cuantos KB; más de esto no es un pase.
    static let maxPassSize = 5 * 1024 * 1024

    /// Lo que manda la API (`apple-wallet.controller.ts`): `application/vnd.apple.pkpass` (sin importar
    /// mayúsculas ni parámetros), un ZIP firmado (empieza con los bytes `50 4B 03 04`) y de un tamaño razonable.
    /// Si no, no se entrega a PassKit.
    static func isApplePass(_ file: APIFile) -> Bool {
        let type = file.contentType?.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return type == "application/vnd.apple.pkpass"
            && file.data.count <= maxPassSize
            && file.data.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }

    // MARK: - Lista de espera

    func entries(eventId: String?) async throws -> [WaitlistEntry] {
        let variables: [String: JSONValue] = eventId.map { ["eventId": .string($0)] } ?? [:]
        return try await api.perform(TicketOperations.waitlistEntries, variables: variables).waitlistEntries.map { $0.toDomain() }
    }

    func join(_ request: JoinWaitlistRequest) async throws -> JoinWaitlistOutcome {
        var input: [String: JSONValue] = ["eventId": .string(request.eventId), "partySize": .int(request.partySize)]
        if let sessionId = request.sessionId {
            input["sessionId"] = .string(sessionId)
        }
        return try await api.perform(TicketOperations.joinWaitlist, variables: ["input": .object(input)]).joinWaitlist.toDomain()
    }

    func leave(entryId: WaitlistEntry.ID) async throws -> WaitlistEntry {
        try await api.perform(TicketOperations.leaveWaitlist, variables: ["waitlistEntryId": .string(entryId)])
            .leaveWaitlist.toDomain()
    }

    func event(id: String) async throws -> RegisteredEvent {
        try await api.perform(TicketOperations.waitlistEvent, variables: ["id": .string(id)]).event.toDomain()
    }
}

/// Las operaciones de boletos y de la lista de espera. Su texto vive en `Data/Operations`.
enum TicketOperations {
    static let tickets = GraphQLOperation<TicketsResponse>("Tickets", bundle: .module)
    static let ticket = GraphQLOperation<TicketResponse>("Ticket", bundle: .module)
    static let shareTicket = GraphQLOperation<ShareTicketResponse>("ShareTicket", bundle: .module)
    static let sharedTicket = GraphQLOperation<SharedTicketResponse>("SharedTicket", bundle: .module)
    static let claimSharedTicket = GraphQLOperation<ClaimSharedTicketResponse>("ClaimSharedTicket", bundle: .module)
    static let waitlistEntries = GraphQLOperation<WaitlistEntriesResponse>("WaitlistEntries", bundle: .module)
    static let joinWaitlist = GraphQLOperation<JoinWaitlistResponse>("JoinWaitlist", bundle: .module)
    static let leaveWaitlist = GraphQLOperation<LeaveWaitlistResponse>("LeaveWaitlist", bundle: .module)
    static let waitlistEvent = GraphQLOperation<WaitlistEventResponse>("WaitlistEvent", bundle: .module)
}
