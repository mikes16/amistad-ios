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

/// El token de la sesión, siempre el mismo.
private struct SignedIn: AccessTokenProviding {
    func accessToken() async -> AccessToken { .bearer("tok_sesion") }
}

@Suite("Boletos y lista de espera: operaciones y mapeo")
struct TicketsMappingTests {
    @Test func operationsShipWithTheModule() throws {
        let names = GraphQLDocuments.names(in: TicketOperations.tickets.bundle)
        for name in ["ClaimSharedTicket", "JoinWaitlist", "LeaveWaitlist", "ShareTicket", "SharedTicket", "Ticket", "Tickets", "WaitlistEntries", "WaitlistEvent"] {
            #expect(names.contains(name), "\(name)")
        }
        #expect(try TicketOperations.shareTicket.document().hasPrefix("mutation ShareTicket("))
        #expect(try TicketOperations.joinWaitlist.document().hasPrefix("mutation JoinWaitlist("))
    }

    @Test func ticketsMap() throws {
        let full = try response("Tickets.full", as: TicketsResponse.self).tickets.map { $0.toDomain() }
        let ticket = try #require(full.first)
        #expect(ticket.kind == .pass && ticket.status == .active)
        #expect(ticket.holders == [Ticket.Holder(name: "TicketHolder.name", personId: "ticketholder_1")])
        #expect(ticket.checkins.first?.sessionId == "ticketcheckin_1")
        #expect(ticket.shared)
        #expect(ticket.event.endsOn == CalendarDay(year: 2026, month: 12, day: 13))

        let minimal = try #require(try response("Tickets.minimal", as: TicketsResponse.self).tickets.first).toDomain()
        #expect(minimal.sessionId == nil && minimal.sessionStartsAt == nil)
        #expect(minimal.holders.first?.personId == nil)
        #expect(minimal.event.title.en == nil)

        for name in ["Ticket.full", "Ticket.minimal"] {
            _ = try response(name, as: TicketResponse.self).ticket.toDomain()
        }
        for name in ["ClaimSharedTicket.full", "ClaimSharedTicket.minimal"] {
            _ = try response(name, as: ClaimSharedTicketResponse.self).claimSharedTicket.toDomain()
        }
    }

    @Test func aSharedTicketMaps() throws {
        let full = try response("SharedTicket.full", as: SharedTicketResponse.self).sharedTicket.toDomain()
        #expect(full.holderNames == ["SharedTicket.holderNames"])
        let minimal = try response("SharedTicket.minimal", as: SharedTicketResponse.self).sharedTicket.toDomain()
        #expect(minimal.sessionStartsAt == nil)
        #expect(minimal.claimed)
    }

    @Test func aShareLinkMapsOnlyIfItIsHTTPS() throws {
        let link = try response("ShareTicket.full", as: ShareTicketResponse.self).shareTicket.toDomain()
        #expect(link.url.absoluteString == "https://example.org/ticketsharelink/url")
        let bad = try decode(#"{"shareTicket": {"url": "javascript:alert(1)", "expiresAt": "2026-12-13T11:00:00Z"}}"#, as: ShareTicketResponse.self)
        #expect(throws: APIError.self) { try bad.shareTicket.toDomain() }
    }

    @Test func everyJoinResultMaps() throws {
        func join(_ name: String) throws -> JoinWaitlistOutcome {
            try response("JoinWaitlist.\(name)", as: JoinWaitlistResponse.self).joinWaitlist.toDomain()
        }
        guard case .joined(let entry) = try join("WaitlistEntry.full") else {
            Issue.record("Debía ser la entrada")
            return
        }
        #expect(entry.position == 1 && entry.partySize == 1)
        #expect(try join("WaitlistEntry.minimal") != nil)
        #expect(try join("AlreadyOnWaitlist.full") == .alreadyOnWaitlist(entryId: "alreadyonwaitlist_1"))
        #expect(try join("AlreadyOnWaitlist.minimal") == .alreadyOnWaitlist(entryId: nil))
        #expect(try join("EventNotOpen.full") == .eventNotOpen(message: "EventNotOpen.message"))
        #expect(try join("PartyTooLarge.full") == .partyTooLarge(maxPartySize: 1))
        #expect(try join("WaitlistNotAvailable.full") == .notAvailable(.unknown, message: "WaitlistNotAvailable.message"))

        let places = try decode(#"{"joinWaitlist": {"__typename": "WaitlistNotAvailable", "code": "c", "message": "m", "reason": "places_available"}}"#, as: JoinWaitlistResponse.self)
        #expect(try places.joinWaitlist.toDomain() == .notAvailable(.placesAvailable, message: "m"))
        let unknown = try decode(#"{"joinWaitlist": {"__typename": "Otro"}}"#, as: JoinWaitlistResponse.self)
        #expect(throws: APIError.self) { try unknown.joinWaitlist.toDomain() }
    }

    @Test func entriesAndTheirEventMap() throws {
        let entries = try response("WaitlistEntries.full", as: WaitlistEntriesResponse.self).waitlistEntries.map { $0.toDomain() }
        #expect(entries.first?.status != nil)
        _ = try response("WaitlistEntries.minimal", as: WaitlistEntriesResponse.self)
        _ = try response("LeaveWaitlist.full", as: LeaveWaitlistResponse.self).leaveWaitlist.toDomain()
        _ = try response("LeaveWaitlist.minimal", as: LeaveWaitlistResponse.self).leaveWaitlist.toDomain()
        let event = try response("WaitlistEvent.full", as: WaitlistEventResponse.self).event.toDomain()
        #expect(event.cancelled, "Un evento cancelado se lee de su estado")
        #expect(event.title.en == "LocalizedText.en")
        _ = try response("WaitlistEvent.minimal", as: WaitlistEventResponse.self).event.toDomain()

        #expect(WaitlistEntry.Status(apiValue: "nuevo") == .unknown)
    }
}

@Suite("Boletos y lista de espera: repositorio real")
struct TicketsRepositoryTests {
    @Test func ticketsAndOneTicket() async throws {
        let api = RecordingAPI(responding: try sample("Tickets.full"))
        let tickets = try await RegistrationFeature.liveTicketsRepository(api: api.client).tickets()

        #expect(api.requests.first?.operationName == "Tickets")
        #expect(api.requests.first?.variables.isEmpty == true)
        #expect(tickets.count == 1)

        let single = RecordingAPI(responding: try sample("Ticket.full"))
        _ = try await RegistrationFeature.liveTicketsRepository(api: single.client).ticket(id: "t_1")
        #expect(single.requests.first?.variables == ["id": .string("t_1")])
    }

    @Test func sharingSendsTheTicketWithoutAKey() async throws {
        let api = RecordingAPI(responding: try sample("ShareTicket.full"))
        _ = try await RegistrationFeature.liveTicketsRepository(api: api.client).share(ticketId: "t_1")

        let sent = try #require(api.requests.first)
        #expect(sent.operationName == "ShareTicket")
        #expect(sent.variables == ["ticketId": .string("t_1")])
        #expect(sent.header("Idempotency-Key") == nil, "Compartir no crea registros ni cobra")
    }

    @Test func aSharedTicketAndClaimingItSendTheToken() async throws {
        let shared = RecordingAPI(responding: try sample("SharedTicket.full"))
        _ = try await RegistrationFeature.liveTicketsRepository(api: shared.client).sharedTicket(token: "tok_abc")
        #expect(shared.requests.first?.variables == ["token": .string("tok_abc")])

        let claim = RecordingAPI(responding: try sample("ClaimSharedTicket.full"))
        _ = try await RegistrationFeature.liveTicketsRepository(api: claim.client).claimSharedTicket(token: "tok_abc")
        #expect(claim.requests.first?.operationName == "ClaimSharedTicket")
        #expect(claim.requests.first?.variables == ["token": .string("tok_abc")])
    }

    @Test func theWaitlist() async throws {
        let api = RecordingAPI { request in
            switch request.operationName {
            case "JoinWaitlist": return (try? sample("JoinWaitlist.WaitlistEntry.full")) ?? Data()
            case "LeaveWaitlist": return (try? sample("LeaveWaitlist.full")) ?? Data()
            case "WaitlistEvent": return (try? sample("WaitlistEvent.full")) ?? Data()
            default: return (try? sample("WaitlistEntries.full")) ?? Data()
            }
        }
        let repository = RegistrationFeature.liveWaitlistRepository(api: api.client)

        _ = try await repository.entries(eventId: "ev_2")
        _ = try await repository.entries(eventId: nil)
        _ = try await repository.join(JoinWaitlistRequest(eventId: "ev_2", sessionId: "se_1", partySize: 3))
        _ = try await repository.join(JoinWaitlistRequest(eventId: "ev_3", sessionId: nil, partySize: 1))
        _ = try await repository.leave(entryId: "w_1")
        _ = try await repository.event(id: "ev_2")

        let sent = api.requests
        #expect(sent.map(\.operationName) == ["WaitlistEntries", "WaitlistEntries", "JoinWaitlist", "JoinWaitlist", "LeaveWaitlist", "WaitlistEvent"])
        #expect(sent[0].variables == ["eventId": .string("ev_2")])
        #expect(sent[1].variables.isEmpty)
        #expect(sent[2].variables == ["input": .object(["eventId": .string("ev_2"), "sessionId": .string("se_1"), "partySize": .int(3)])])
        #expect(sent[3].variables == ["input": .object(["eventId": .string("ev_3"), "partySize": .int(1)])])
        #expect(sent[4].variables == ["waitlistEntryId": .string("w_1")])
        #expect(sent[5].variables == ["id": .string("ev_2")])
        #expect(sent.allSatisfy { $0.header("Idempotency-Key") == nil })
    }

    @Test func acceptingAnOfferSendsTheEntry() async throws {
        let api = RecordingAPI(responding: try sample("CreateRegistration.Registration.full"))
        let request = RegistrationRequest(
            quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1"]),
            expectedTotal: 25000,
            payment: .payLater(.cash),
            waitlistEntryId: "w_1"
        )
        _ = try await RegistrationFeature.liveRepository(api: api.client).register(request, idempotencyKey: UUID())

        guard case .object(let input) = api.requests.first?.variables["input"] else {
            Issue.record("Sin input")
            return
        }
        #expect(input["waitlistEntryId"] == .string("w_1"))
    }

    @Test func theApplePassComesWithTheSession() async throws {
        let api = RecordingAPI(tokenProvider: SignedIn()) { _ in (200, Data("pkpass".utf8)) }
        let data = try await RegistrationFeature.liveWalletPassRepository(api: api.client).applePass(ticketId: "t_1")

        let sent = try #require(api.requests.first)
        #expect(data == Data("pkpass".utf8))
        #expect(sent.method == "GET")
        #expect(sent.url?.path.hasSuffix("/files/tickets/t_1/pass.pkpass") == true)
        #expect(sent.header("Authorization") == "Bearer tok_sesion")
        #expect(sent.header("X-App") == "amistad")
    }

    @Test func applePassErrorsKeepTheirCode() async throws {
        for (status, code) in [(404, "not_found"), (503, "not_configured"), (403, "feature_disabled")] {
            let body = Data(#"{"errors": [{"message": "m", "extensions": {"code": "\#(code)"}}]}"#.utf8)
            let api = RecordingAPI { _ in (status, body) }
            do {
                _ = try await RegistrationFeature.liveWalletPassRepository(api: api.client).applePass(ticketId: "t_1")
                Issue.record("Debía fallar")
            } catch {
                #expect(AppError(error).code == code)
            }
        }
        let empty = RecordingAPI { _ in (500, Data()) }
        await #expect(throws: APIError.self) {
            _ = try await RegistrationFeature.liveWalletPassRepository(api: empty.client).applePass(ticketId: "t_1")
        }
    }
}

@Suite("Boletos: el archivo del teléfono")
struct FileTicketStoreTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("boletos-\(UUID().uuidString)", isDirectory: true)
    }

    @Test func savesReadsAndClears() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RegistrationFeature.ticketStore(directory: directory)
        #expect(await store.load() == nil)

        let saved = SavedTickets(tickets: Ticket.samples, savedAt: Sample.now)
        await store.save(saved)
        #expect(await store.load() == saved, "Todo vuelve igual, también las entradas y los pases")

        // Otra instancia (la app se reinició) lee lo mismo.
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == saved)

        await store.clear()
        #expect(await store.load() == nil)
    }

    @Test func aFileItDoesNotUnderstandIsNothing() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("no es json".utf8).write(to: directory.appendingPathComponent("tickets.json"))
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == nil)

        try Data(#"{"version": 99, "savedAt": 0, "tickets": []}"#.utf8).write(to: directory.appendingPathComponent("tickets.json"))
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == nil, "De otra versión del formato, se descarta")
    }
}
