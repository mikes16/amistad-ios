import AmistadAPI
import AmistadCore
import Foundation

/// Mis boletos, el pase de Apple Wallet y la lista de espera contra la API.
struct GraphQLTicketsRepository: TicketsRepository, WalletPassRepository, WaitlistRepository {
    let api: GraphQLClient

    // MARK: - Boletos

    func tickets() async throws -> [Ticket] {
        try await api.perform(TicketOperations.tickets).tickets.map { $0.toDomain() }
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
        let id = ticketId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? ticketId
        return try await api.file(at: "files/tickets/\(id)/pass.pkpass")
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
