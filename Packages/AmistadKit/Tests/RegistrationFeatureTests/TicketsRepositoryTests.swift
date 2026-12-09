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

    @Test func checkinModesAreTheAPIsWords() {
        #expect(CheckinMode(apiValue: "single_use") == .singleUse)
        #expect(CheckinMode(apiValue: "per_session") == .perSession)
        #expect(CheckinMode(apiValue: "per_day") == .perDay)
        #expect(CheckinMode(apiValue: "per_week") == .unknown)
    }

    @Test func ticketsMap() throws {
        let full = try response("Tickets.full", as: TicketsResponse.self).tickets.map { $0.toDomain() }
        let ticket = try #require(full.first)
        #expect(ticket.kind == .pass && ticket.status == .active)
        #expect(ticket.holders == [Ticket.Holder(attendeeId: "ticketholder_1", name: "TicketHolder.name", personId: "ticketholder_1")])
        #expect(ticket.checkins.first?.sessionId == "ticketcheckin_1")
        #expect(ticket.checkins.first?.attendeeId == "ticketcheckin_1")
        #expect(ticket.checkins.first?.mode == .perDay)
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
        #expect(full.mine, "Ya es mío: lo dice la API")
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
        #expect(event.event.cancelled, "Un evento cancelado se lee de su estado")
        #expect(event.event.title.en == "LocalizedText.en")
        #expect(event.sessionStarts == ["eventsession_1": Sample.date("2026-12-13T17:00:00Z")])
        _ = try response("WaitlistEvent.minimal", as: WaitlistEventResponse.self).event.toDomain()

        #expect(WaitlistEntry.Status(apiValue: "nuevo") == .unknown)
    }
}

@Suite("Boletos y lista de espera: repositorio real")
struct TicketsRepositoryTests {
    @Test func ticketsAndOneTicket() async throws {
        let api = RecordingAPI(responding: try sample("Tickets.full"))
        let tickets = try await RegistrationFeature.liveTicketsRepository(api: api.client).tickets(includePast: false)
        _ = try await RegistrationFeature.liveTicketsRepository(api: api.client).tickets(includePast: true)

        #expect(api.requests.first?.operationName == "Tickets")
        #expect(api.requests.map(\.variables) == [["includePast": .bool(false)], ["includePast": .bool(true)]])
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

    /// Un pase como lo manda la API: su tipo y un ZIP (empieza con `PK\u{3}\u{4}`).
    private static let pass = Data([0x50, 0x4B, 0x03, 0x04]) + Data("resto del pase".utf8)

    private func applePass(
        _ ticketId: String = "t_1",
        type: String? = "application/vnd.apple.pkpass",
        body: Data = pass
    ) async throws -> (Data, RecordingAPI) {
        let api = RecordingAPI(appVersion: "4.5.6", tokenProvider: SignedIn(), respondFile: { _ in RecordedResponse(body: body, contentType: type) })
        let data = try await RegistrationFeature.liveWalletPassRepository(api: api.client).applePass(ticketId: ticketId)
        return (data, api)
    }

    @Test func theApplePassComesFromTheAPIWithTheSession() async throws {
        let (data, api) = try await applePass()

        let sent = try #require(api.requests.first)
        #expect(data == Self.pass)
        #expect(sent.method == "GET")
        // A la API (su servidor y bajo su raíz, donde vive `graphql`): el token solo va ahí.
        #expect(sent.url == URL(string: "files/tickets/t_1/pass.pkpass", relativeTo: api.endpoint)?.absoluteURL)
        #expect(sent.url?.host == "api.test")
        #expect(sent.header("Authorization") == "Bearer tok_sesion")
        #expect(sent.header("X-App") == "amistad")
        #expect(sent.header("X-Platform") == "ios")
        #expect(sent.header("X-App-Version") == "4.5.6")
    }

    @Test func aTicketIdIsOnlyOnePieceOfThePath() async throws {
        // Lo que podría salirse de `files/tickets/` no se pide.
        for id in ["..", ".", "", "../../graphql", "a/b", "https://otro.test/x", "a\\b"] {
            do {
                _ = try await applePass(id)
                Issue.record("Se pidió \(id)")
            } catch {
                #expect(AppError(error).reason == .failed, "\(id)")
            }
        }

        // Lo demás va codificado, en su lugar.
        let (_, api) = try await applePass("t 1ñ")
        #expect(api.requests.first?.url?.absoluteString.hasSuffix("/files/tickets/t%201%C3%B1/pass.pkpass") == true)
    }

    @Test func whatIsNotAPassIsNotHandedToWallet() async throws {
        let notPasses: [(String?, Data, String)] = [
            ("application/json", Self.pass, "otro tipo"),
            (nil, Self.pass, "sin tipo"),
            ("application/vnd.apple.pkpass", Data("pkpass".utf8), "no es un ZIP"),
            ("application/vnd.apple.pkpass", Data(), "vacío"),
            ("application/vnd.apple.pkpass", Self.pass + Data(count: GraphQLTicketsRepository.maxPassSize), "demasiado grande"),
        ]
        for (type, body, why) in notPasses {
            do {
                _ = try await applePass(type: type, body: body)
                Issue.record("Se aceptó: \(why)")
            } catch {
                #expect(AppError(error).code == "invalid_pass", "\(why)")
            }
        }

        // El tipo sin importar mayúsculas ni parámetros, y hasta el límite.
        let biggest = Self.pass + Data(count: GraphQLTicketsRepository.maxPassSize - Self.pass.count)
        _ = try await applePass(type: "Application/VND.Apple.pkpass ; charset=binary", body: biggest)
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

        let saved = SavedTickets(tickets: Ticket.samples, savedAt: Sample.now, owner: "cuenta-1")
        await store.save(saved)
        #expect(await store.load() == saved, "Todo vuelve igual, también las entradas y los pases")

        // Otra instancia (la app se reinició) lee lo mismo.
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == saved)

        #expect(await store.clear())
        #expect(await store.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("tickets.json").path))
    }

    @Test func aFileItDoesNotUnderstandIsNothingAndIsRemoved() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("tickets.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("no es json".utf8).write(to: file)
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        try Data(#"{"version": 99, "savedAt": 0, "owner": "cuenta-1", "tickets": []}"#.utf8).write(to: file)
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == nil, "De otra versión del formato, se descarta")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aFileWithoutOwnerIsNotReadAndIsRemoved() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("tickets.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // El formato anterior (versión 1) no llevaba dueño.
        let old = #"{"version": 1, "savedAt": 0, "tickets": [{"id": "t_1", "code": "AMS1.k.t_1.s", "kind": "ticket", "status": "active", "holders": [], "checkins": [], "registrationId": "r_1", "shared": false, "event": {"id": "ev_1", "titleEs": "Retiro", "startsOn": "2026-12-18", "endsOn": "2026-12-20", "cancelled": false}}]}"#
        try Data(old.utf8).write(to: file)
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // Lo mismo, con versión y dueño, sí se lee: lo que lo descarta es eso.
        try Data(old.replacingOccurrences(of: #""version": 1,"#, with: #""version": 3, "owner": "cuenta-1","#).utf8).write(to: file)
        #expect(await RegistrationFeature.ticketStore(directory: directory).load()?.tickets.map(\.id) == ["t_1"])

        // Ni uno de este formato sin dueño.
        try Data(#"{"version": 3, "savedAt": 0, "tickets": []}"#.utf8).write(to: file)
        #expect(await RegistrationFeature.ticketStore(directory: directory).load() == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func clearingWithNothingSavedLeavesNothing() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(await RegistrationFeature.ticketStore(directory: directory).clear())
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("tickets.json").path))
    }

    @Test func theFileIsWrittenAtOnceProtectedAndOutOfBackups() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = FileLog()
        let store = FileTicketStore(files: log.files(directory: directory))
        await store.save(SavedTickets(tickets: Ticket.samples, savedAt: Sample.now, owner: "cuenta-1"))

        #expect(log.written == [.init(name: "tickets.json", options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])])
        #expect(log.excludedFromBackup == [directory.lastPathComponent, "tickets.json"], "La carpeta y el archivo")
    }

    @Test func whenTheFileCannotBeRemovedItIsEmptied() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileTicketStore(directory: directory, removeItem: { _ in throw CocoaError(.fileWriteNoPermission) })
        await store.save(SavedTickets(tickets: Ticket.samples, savedAt: Sample.now, owner: "cuenta-1"))

        #expect(await store.clear(), "No se pudo quitar, pero ya no queda nada que leer")
        #expect(await store.load() == nil)
        let left = try Data(contentsOf: directory.appendingPathComponent("tickets.json"))
        #expect(!String(decoding: left, as: UTF8.self).contains("AMS1"), "Sin boletos")
        #expect(!String(decoding: left, as: UTF8.self).contains("cuenta-1"), "Sin dueño")
    }

    @Test func whenItCannotBeRemovedNorEmptiedItSaysSo() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        // En lugar del archivo hay una carpeta con algo dentro: no se puede quitar ni escribir encima.
        let blocked = directory.appendingPathComponent("tickets.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocked.appendingPathComponent("algo"))
        let store = FileTicketStore(directory: directory, removeItem: { _ in throw CocoaError(.fileWriteNoPermission) })

        #expect(await store.clear() == false)
    }

    @Test func aSaveThatFailsLeavesNothingOld() async throws {
        let directory = folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Lo de antes quedó donde ya no se puede escribir (una carpeta en lugar del archivo).
        let blocked = directory.appendingPathComponent("tickets.json", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocked.appendingPathComponent("algo"))
        let store = RegistrationFeature.ticketStore(directory: directory)

        await store.save(SavedTickets(tickets: Ticket.samples, savedAt: Sample.now, owner: "cuenta-1"))

        #expect(!FileManager.default.fileExists(atPath: blocked.path), "No se deja lo de antes")
    }
}
