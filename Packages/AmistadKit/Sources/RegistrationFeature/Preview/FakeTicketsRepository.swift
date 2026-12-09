import AmistadCore
import Foundation

/// Mis boletos, el pase de Apple Wallet y la lista de espera, sin red. Para vistas previas y pruebas.
///
/// Guarda lo que se pidió, en orden, y contesta con lo que se le dio. `setFailure(_:)` hace fallar todo desde
/// ahí (p. ej. sin conexión), y cada respuesta se puede cambiar.
public actor FakeTicketsRepository: TicketsRepository, WalletPassRepository, WaitlistRepository {
    private var mine: [Ticket]
    private var shared: [String: SharedTicket]
    private var claimed: [String: String] = [:]
    private var entries: [WaitlistEntry]
    private var events: [String: RegisteredEvent]
    private let sessionStarts: [String: Date]
    private var joinOutcomes: [JoinWaitlistOutcome] = []
    private var error: (any Error)?
    private var passError: AppError?
    private var shares = 0

    public private(set) var ticketsRequests = 0
    /// `includePast` de cada vez que se pidieron mis boletos.
    public private(set) var includePastRequests: [Bool] = []
    public private(set) var ticketRequests: [Ticket.ID] = []
    public private(set) var shareRequests: [Ticket.ID] = []
    public private(set) var sharedRequests: [String] = []
    public private(set) var claimRequests: [String] = []
    public private(set) var passRequests: [Ticket.ID] = []
    public private(set) var entriesRequests: [String?] = []
    public private(set) var joinRequests: [JoinWaitlistRequest] = []
    public private(set) var leaveRequests: [WaitlistEntry.ID] = []
    public private(set) var eventRequests: [String] = []

    /// - Parameters:
    ///   - tickets: mis boletos.
    ///   - shared: los boletos de enlaces compartidos, por token.
    ///   - entries: mis entradas en listas de espera.
    ///   - events: los eventos que se pueden pedir por id (los de las entradas).
    ///   - sessionStarts: cuándo empieza cada función de esos eventos, por id.
    ///   - failing: si es `true`, todo falla sin conexión.
    public init(
        tickets: [Ticket] = Ticket.samples,
        shared: [String: SharedTicket] = ["tok_1": .sample],
        entries: [WaitlistEntry] = [],
        events: [RegisteredEvent] = [MyRegistration.samples[0].event, MyRegistration.samples[1].event],
        sessionStarts: [String: Date] = [:],
        failing: Bool = false
    ) {
        self.sessionStarts = sessionStarts
        error = failing ? AppError(.offline) : nil
        mine = tickets
        self.shared = shared
        self.entries = entries
        self.events = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: (any Error)?) {
        self.error = error
    }

    /// Bajar el pase de Apple Wallet falla con esto.
    public func setPassFailure(_ error: AppError?) {
        passError = error
    }

    /// Desde ahora, mis boletos son estos (lo que la API diría con red).
    public func setTickets(_ tickets: [Ticket]) {
        mine = tickets
    }

    /// Desde ahora, el enlace de `token` contesta esto (p. ej. `mine` con otra sesión).
    public func setShared(_ ticket: SharedTicket, token: String) {
        shared[token] = ticket
    }

    /// Las siguientes veces que me anote contesta esto, en orden.
    public func enqueueJoin(_ outcomes: JoinWaitlistOutcome...) {
        joinOutcomes.append(contentsOf: outcomes)
    }

    public func setEntries(_ entries: [WaitlistEntry]) {
        self.entries = entries
    }

    // MARK: - TicketsRepository

    /// Sin `includePast`, como la API: sin los de eventos que ya terminaron (a la hora de `Sample.now`).
    public func tickets(includePast: Bool) async throws -> [Ticket] {
        ticketsRequests += 1
        includePastRequests.append(includePast)
        if let error { throw error }
        return includePast ? mine : mine.filter { !$0.eventEnded(now: Sample.now) }
    }

    public func ticket(id: Ticket.ID) async throws -> Ticket {
        ticketRequests.append(id)
        if let error { throw error }
        guard let ticket = mine.first(where: { $0.id == id }) else { throw AppError(.failed, code: "not_found") }
        return ticket
    }

    public func share(ticketId: Ticket.ID) async throws -> TicketShareLink {
        shareRequests.append(ticketId)
        if let error { throw error }
        guard let ticket = mine.first(where: { $0.id == ticketId }), !ticket.shared else {
            throw AppError(.failed, code: "not_found")
        }
        guard ticket.status == .active else { throw AppError(.failed, code: "validation_failed") }
        shares += 1
        return TicketShareLink(url: URL(string: "https://somosamistad.org/boleto/tok_share_\(shares)")!, expiresAt: Sample.now.addingTimeInterval(7 * 86400))
    }

    public func sharedTicket(token: String) async throws -> SharedTicket {
        sharedRequests.append(token)
        if let error { throw error }
        guard let ticket = shared[token] else { throw AppError(.failed, code: "not_found") }
        return ticket
    }

    public func claimSharedTicket(token: String) async throws -> Ticket {
        claimRequests.append(token)
        if let error { throw error }
        // Como la API: un enlace ya guardado en una cuenta no se vuelve a guardar, salvo que ya sea mío (no lo gasta).
        guard let ticket = shared[token], !ticket.claimed || ticket.mine else { throw AppError(.failed, code: "not_found") }
        // Desde ahora el enlace dice que ya se guardó, y que es mío.
        shared[token] = SharedTicket(
            code: ticket.code, kind: ticket.kind, status: ticket.status, holderNames: ticket.holderNames,
            sessionStartsAt: ticket.sessionStartsAt, event: ticket.event, expiresAt: ticket.expiresAt,
            claimed: ticket.mine ? ticket.claimed : true, mine: true
        )
        let saved = Ticket(
            id: "t_shared_\(token)",
            code: ticket.code,
            kind: ticket.kind,
            status: ticket.status,
            holders: ticket.holderNames.enumerated().map { Ticket.Holder(attendeeId: "a_shared_\($0.offset)", name: $0.element, personId: nil) },
            checkins: [],
            registrationId: "r_shared",
            sessionId: nil,
            sessionStartsAt: ticket.sessionStartsAt,
            shared: true,
            event: ticket.event
        )
        if !mine.contains(where: { $0.id == saved.id }) {
            mine.append(saved)
        }
        return saved
    }

    // MARK: - WalletPassRepository

    public func applePass(ticketId: Ticket.ID) async throws -> Data {
        passRequests.append(ticketId)
        if let error { throw error }
        if let passError { throw passError }
        return Data("pkpass:\(ticketId)".utf8)
    }

    // MARK: - WaitlistRepository

    public func entries(eventId: String?) async throws -> [WaitlistEntry] {
        entriesRequests.append(eventId)
        if let error { throw error }
        return entries.filter { entry in eventId.map { entry.eventId == $0 } ?? true }
    }

    public func join(_ request: JoinWaitlistRequest) async throws -> JoinWaitlistOutcome {
        joinRequests.append(request)
        if let error { throw error }
        if !joinOutcomes.isEmpty {
            return joinOutcomes.removeFirst()
        }
        let entry = WaitlistEntry(
            id: "w_\(joinRequests.count)",
            eventId: request.eventId,
            sessionId: request.sessionId,
            partySize: request.partySize,
            status: .waiting,
            position: entries.filter { $0.eventId == request.eventId && $0.status == .waiting }.count + 1,
            offerExpiresAt: nil
        )
        entries.append(entry)
        return .joined(entry)
    }

    public func leave(entryId: WaitlistEntry.ID) async throws -> WaitlistEntry {
        leaveRequests.append(entryId)
        if let error { throw error }
        guard let entry = entries.first(where: { $0.id == entryId }) else { throw AppError(.failed, code: "not_found") }
        entries.removeAll { $0.id == entryId }
        return WaitlistEntry(
            id: entry.id,
            eventId: entry.eventId,
            sessionId: entry.sessionId,
            partySize: entry.partySize,
            status: .left,
            position: nil,
            offerExpiresAt: entry.offerExpiresAt
        )
    }

    public func event(id: String) async throws -> WaitlistEvent {
        eventRequests.append(id)
        if let error { throw error }
        guard let event = events[id] else { throw AppError(.failed, code: "not_found") }
        return WaitlistEvent(event: event, sessionStarts: sessionStarts)
    }
}

/// Boletos guardados en memoria, en lugar de un archivo. Para vistas previas y pruebas.
public actor MemoryTicketStore: TicketStore {
    public private(set) var saved: SavedTickets?
    public private(set) var clears = 0
    public private(set) var saves = 0
    /// Borrar falla (como un archivo que el sistema no deja quitar): lo guardado se queda.
    public private(set) var clearFails = false

    public init(saved: SavedTickets? = nil) {
        self.saved = saved
    }

    public func setClearFails(_ fails: Bool) {
        clearFails = fails
    }

    public func load() async -> SavedTickets? {
        saved
    }

    public func save(_ saved: SavedTickets) async {
        saves += 1
        self.saved = saved
    }

    public func clear() async -> Bool {
        clears += 1
        guard !clearFails else { return false }
        saved = nil
        return true
    }
}

public extension Ticket {
    /// Mis boletos de ejemplo: el boleto de la función de una obra para tres, y un pase de un congreso de dos
    /// días con una entrada ya marcada.
    static let samples: [Ticket] = [
        Ticket(
            id: "t_1",
            code: "AMS1.k.r1.s",
            kind: .ticket,
            status: .active,
            holders: [
                Holder(attendeeId: "a_3", name: "Daniel López", personId: "p_3"),
                Holder(attendeeId: "a_1", name: "Ana López", personId: "p_1"),
                Holder(attendeeId: "a_4", name: "Mateo López", personId: "p_4"),
            ],
            checkins: [],
            registrationId: "r_1",
            sessionId: "se_1",
            sessionStartsAt: Sample.date("2026-12-19T00:00:00Z"),
            shared: false,
            event: MyRegistration.samples[0].event
        ),
        Ticket(
            id: "t_2",
            code: "AMS1.k.r2.s",
            kind: .pass,
            status: .active,
            holders: [Holder(attendeeId: "a_1", name: "Ana López", personId: "p_1")],
            checkins: [
                Checkin(id: "c_1", attendeeId: "a_1", mode: .perDay, scannedAt: Sample.date("2026-12-11T15:42:00Z"), dayId: "d_1", sessionId: nil),
            ],
            registrationId: "r_1",
            sessionId: nil,
            sessionStartsAt: nil,
            shared: false,
            event: MyRegistration.samples[0].event
        ),
    ]
}

public extension SharedTicket {
    /// Un boleto compartido de ejemplo, activo, que todavía no se guarda en ninguna cuenta.
    static let sample = SharedTicket(
        code: "AMS1.k.r9.s",
        kind: .ticket,
        status: .active,
        holderNames: ["Luis Pérez", "Sofía Pérez"],
        sessionStartsAt: Sample.date("2026-12-19T00:00:00Z"),
        event: MyRegistration.samples[0].event,
        expiresAt: Sample.date("2026-12-21T06:00:00Z"),
        claimed: false
    )
}

public extension TicketsViewModel {
    /// Mis boletos de ejemplo. `.offline`: sin conexión, con lo guardado en el teléfono.
    static func preview(_ scenario: PreviewScenario = .samples) -> TicketsViewModel {
        let session = FixedSession(isSignedIn: true)
        let repository = FakeTicketsRepository(tickets: scenario == .empty ? [] : Ticket.samples, failing: scenario == .offline)
        let store = MemoryTicketStore(saved: SavedTickets(tickets: Ticket.samples, savedAt: Sample.now, owner: session.accountKey ?? ""))
        return TicketsViewModel(
            scope: .all,
            repository: repository,
            offline: OfflineTickets(store: store, session: session),
            session: session,
            changes: RegistrationChangeCounter(),
            now: { Sample.now }
        )
    }
}

public extension TicketViewModel {
    /// Un boleto de ejemplo, con Apple Wallet encendido.
    static func preview(_ ticket: Ticket = Ticket.samples[0]) -> TicketViewModel {
        let session = FixedSession(isSignedIn: true)
        let repository = FakeTicketsRepository()
        return TicketViewModel(
            ticket: ticket,
            repository: repository,
            passes: repository,
            offline: OfflineTickets(store: MemoryTicketStore(), session: session),
            session: session,
            isWalletEnabled: { true },
            now: { Sample.now }
        )
    }
}

public extension SharedTicketViewModel {
    /// Un boleto compartido de ejemplo, abierto sin sesión.
    static func preview() -> SharedTicketViewModel {
        let session = FixedSession(isSignedIn: false)
        return SharedTicketViewModel(
            token: "tok_1",
            repository: FakeTicketsRepository(),
            offline: OfflineTickets(store: MemoryTicketStore(), session: session),
            session: session,
            changes: RegistrationChangeCounter(),
            now: { Sample.now }
        )
    }
}
