import AmistadCore
import Foundation

public extension StaffProfile {
    /// Daniel, con Entrada y Taquilla en la Obra de Navidad (una función) y Totales en el congreso.
    static let sample = StaffProfile(
        personId: "p_staff",
        name: "Daniel Ramírez",
        events: [
            StaffEvent(
                id: "ev_play",
                title: LocalizedText(es: "Obra de Navidad"),
                startsOn: CalendarDay(year: 2026, month: 12, day: 12),
                endsOn: CalendarDay(year: 2026, month: 12, day: 12),
                grants: [
                    StaffGrant(id: "g_1", permission: .checkin, dayId: nil, sessionId: "se_1", expiresAt: nil, grantedBy: "Laura Méndez"),
                    StaffGrant(id: "g_2", permission: .boxOffice, dayId: nil, sessionId: nil, expiresAt: nil, grantedBy: "Laura Méndez"),
                ]
            ),
            StaffEvent(
                id: "ev_congress",
                title: LocalizedText(es: "Congreso de familias"),
                startsOn: CalendarDay(year: 2027, month: 1, day: 22),
                endsOn: CalendarDay(year: 2027, month: 1, day: 24),
                grants: [
                    StaffGrant(id: "g_3", permission: .totals, dayId: "d_1", sessionId: nil, expiresAt: nil, grantedBy: "Laura Méndez"),
                ]
            ),
        ],
        accessRequests: [],
        ticketKeys: [TicketKey(keyId: "k1", algorithm: "Ed25519", publicKey: "AAAA", pem: "-----BEGIN PUBLIC KEY-----", isCurrent: true)]
    )

    /// Sin permisos: una solicitud pendiente.
    static let noAccess = StaffProfile(
        personId: "p_new",
        name: "Ana Torres",
        events: [],
        accessRequests: [
            StaffAccessRequest(
                id: "rq_1", eventId: nil, eventTitle: nil, permission: nil, status: .pending,
                createdAt: Date(timeIntervalSince1970: 1_796_000_000), decidedAt: nil
            ),
        ],
        ticketKeys: []
    )
}

public extension StaffAssignment {
    /// La Obra de Navidad, hoy: una función que me toca, con Entrada y Taquilla.
    static let sample = StaffAssignment(
        id: "ev_play",
        title: LocalizedText(es: "Obra de Navidad"),
        startsOn: CalendarDay(year: 2026, month: 12, day: 12),
        endsOn: CalendarDay(year: 2026, month: 12, day: 12),
        cancelled: false,
        ticketing: .perPerson,
        checkinMode: .perSession,
        reentryAllowed: false,
        credentials: [.wristband],
        points: ["Puerta 1", "Puerta 2"],
        grants: StaffProfile.sample.events[0].grants,
        days: [],
        sessions: [
            StaffSession(
                id: "se_1", title: LocalizedText(es: "Auditorio A"),
                startsAt: ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 18)) ?? Date(),
                endsAt: nil, dayId: nil, cancelled: false
            ),
        ]
    )
}

public extension RosterRegistration {
    /// Unos registros de ejemplo: pagado, con falta de pago y con una persona que ya no va.
    static let samples: [RosterRegistration] = [
        RosterRegistration(
            id: "r_1", status: .confirmed, sessionId: "se_1", contactName: "Jorge Treviño", phoneLast4: "4567",
            paymentState: .paid, amountDueCents: 0,
            attendees: [
                RosterAttendee(id: "a_1", name: "Jorge Treviño", isActive: true),
                RosterAttendee(id: "a_2", name: "Lucía Treviño", isActive: true),
            ],
            tickets: [
                RosterTicket(id: "t_1", kind: .pass, status: .active, codeHash: "h1", attendeeId: "a_1"),
                RosterTicket(id: "t_2", kind: .pass, status: .active, codeHash: "h2", attendeeId: "a_2"),
            ],
            checkins: [], credentials: []
        ),
        RosterRegistration(
            id: "r_2", status: .pendingPayment, sessionId: "se_1", contactName: "Laura Méndez", phoneLast4: "1200",
            paymentState: .pending, amountDueCents: 25000,
            attendees: [
                RosterAttendee(id: "a_3", name: "Laura Méndez", isActive: true),
                RosterAttendee(id: "a_4", name: "Íñigo Méndez", isActive: false),
            ],
            tickets: [], checkins: [], credentials: []
        ),
    ]
}

/// Servidores sin red, para vistas previas y pruebas: mis permisos fijos, los eventos de una fecha, pedir acceso y la
/// lista por páginas (con `since`, lo que se le diga que cambió).
public actor FakeStaffRepository: StaffRepository, RosterRepository {
    private var profile: StaffProfile
    private var assignmentsByDay: [CalendarDay: [StaffAssignment]]
    private var registrations: [RosterRegistration]
    private var changes: [RosterRegistration] = []
    private var error: (any Error)?
    private var serverTime: Date

    /// Lo que se pidió de la lista, en orden.
    public private(set) var rosterRequests: [(eventId: String, after: String?, since: Date?)] = []
    public private(set) var accessRequests: [(eventId: String?, permission: StaffPermission?)] = []
    public private(set) var searches: [String] = []
    public private(set) var meRequests = 0
    public private(set) var assignmentRequests: [CalendarDay] = []

    public init(
        profile: StaffProfile = .sample,
        assignments: [CalendarDay: [StaffAssignment]] = [CalendarDay(year: 2026, month: 12, day: 12): [.sample]],
        registrations: [RosterRegistration] = RosterRegistration.samples,
        serverTime: Date = Date(timeIntervalSince1970: 1_797_000_000),
        failing: Bool = false
    ) {
        self.profile = profile
        assignmentsByDay = assignments
        self.registrations = registrations
        self.serverTime = serverTime
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con `error` (`nil`: ya no).
    public func setFailure(_ error: (any Error)?) { self.error = error }
    public func setProfile(_ profile: StaffProfile) { self.profile = profile }
    /// Lo que contesta la lista con `since`.
    public func setChanges(_ changes: [RosterRegistration], serverTime: Date) {
        self.changes = changes
        self.serverTime = serverTime
    }

    public func me() async throws -> StaffProfile {
        meRequests += 1
        if let error { throw error }
        return profile
    }

    public func assignments(on date: CalendarDay) async throws -> [StaffAssignment] {
        assignmentRequests.append(date)
        if let error { throw error }
        return assignmentsByDay[date] ?? []
    }

    public func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        accessRequests.append((eventId, permission))
        if let error { throw error }
        return StaffAccessRequest(
            id: "rq_\(accessRequests.count)", eventId: eventId, eventTitle: nil, permission: permission,
            status: .pending, createdAt: serverTime, decidedAt: nil
        )
    }

    public func search(eventId: String, query: String) async throws -> [RosterRegistration] {
        searches.append(query)
        if let error { throw error }
        let words = RosterQuery.normalize(query).split(separator: " ").map(String.init)
        return registrations.filter { registration in
            ([registration.contactName] + registration.attendees.map(\.name)).contains { name in
                let normalized = RosterQuery.normalize(name)
                return words.allSatisfy { normalized.contains($0) }
            }
        }
    }

    public func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage {
        rosterRequests.append((eventId, cursor, since))
        if let error { throw error }
        let source = since == nil ? registrations : changes
        let start = cursor.flatMap(Int.init) ?? 0
        let end = min(source.count, start + first)
        return RosterPage(
            registrations: Array(source[start ..< end]),
            endCursor: end < source.count ? String(end) : nil,
            hasNextPage: end < source.count,
            serverTime: serverTime
        )
    }
}

/// Las listas guardadas en memoria, para vistas previas y pruebas. Un borrado que falla deja la lista marcada: no se
/// entrega hasta que `retryRemovals()` la quite (como `FileRosterStore`).
public actor MemoryRosterStore: RosterStore {
    private var rosters: [String: StoredRoster] = [:]
    private var marked: Set<String> = []
    private var failsRemove = false
    private var failsSave = false
    public private(set) var saves = 0

    public init(_ rosters: [StoredRoster] = []) {
        for roster in rosters { self.rosters[roster.eventId] = roster }
    }

    /// Desde ahora quitar (o guardar) falla, como cuando el sistema no deja.
    public func setFailures(remove: Bool = false, save: Bool = false) {
        failsRemove = remove
        failsSave = save
    }

    /// Lo que no se pudo borrar y quedó marcado.
    public var markedForRemoval: Set<String> { marked }

    public func load(eventId: String) async -> StoredRoster? {
        marked.contains(eventId) ? nil : rosters[eventId]
    }

    public func save(_ roster: StoredRoster) async -> Bool {
        guard !failsSave else { return false }
        saves += 1
        rosters[roster.eventId] = roster
        marked.remove(roster.eventId)
        return true
    }

    public func remove(eventId: String) async -> Bool {
        guard rosters[eventId] != nil else { return true }
        guard !failsRemove else {
            marked.insert(eventId)
            return false
        }
        rosters[eventId] = nil
        marked.remove(eventId)
        return true
    }

    public func eventIds() async -> [String] { rosters.keys.sorted() }

    public func retryRemovals() async -> Bool {
        guard !failsRemove else { return marked.isEmpty }
        for eventId in marked { rosters[eventId] = nil }
        marked = []
        return true
    }
}

/// Mis permisos guardados en memoria, para vistas previas y pruebas. Como `MemoryRosterStore`: un borrado que falla
/// lo deja marcado y no se entrega.
public actor MemoryProfileStore: StaffProfileStore {
    private var stored: StoredStaffProfile?
    private var marked = false
    private var failsRemove = false
    private var failsSave = false

    public init(_ stored: StoredStaffProfile? = nil) {
        self.stored = stored
    }

    public func setFailures(remove: Bool = false, save: Bool = false) {
        failsRemove = remove
        failsSave = save
    }

    /// Lo que hay, se entregue o no.
    public var contents: StoredStaffProfile? { stored }

    public func load() async -> StoredStaffProfile? {
        marked ? nil : stored
    }

    public func save(_ profile: StoredStaffProfile) async -> Bool {
        guard !failsSave else { return false }
        stored = profile
        marked = false
        return true
    }

    public func remove() async -> Bool {
        guard stored != nil else { return true }
        guard !failsRemove else {
            marked = true
            return false
        }
        stored = nil
        marked = false
        return true
    }
}

/// Una sesión de Servidores fija, para vistas previas y pruebas. Como `FixedSession`, y además sale.
@MainActor
public final class FakeStaffSession: StaffAccountSession {
    public var isSignedIn: Bool {
        didSet { generation += 1 }
    }
    public private(set) var generation = 0
    public private(set) var isSigningOut = false
    public var account = "cuenta-1"
    public private(set) var signOuts = 0

    public init(isSignedIn: Bool = true) {
        self.isSignedIn = isSignedIn
    }

    public var accountKey: String? { isSignedIn ? account : nil }

    /// Sale y vuelve a entrar con otra cuenta: otra generación.
    public func switchAccount() {
        generation += 1
        account = "cuenta-\(generation + 1)"
    }

    public func signOut() async {
        signOuts += 1
        isSignedIn = false
    }
}

// MARK: - Vistas previas

public extension StaffEntryViewModel {
    static func preview(signedIn: Bool = true, profile: StaffProfile = .sample) -> StaffEntryViewModel {
        let session = FakeStaffSession(isSignedIn: signedIn)
        let repository = FakeStaffRepository(profile: profile)
        return StaffEntryViewModel(
            repository: repository,
            session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository)
        )
    }
}

public extension TodayViewModel {
    static func preview() -> TodayViewModel {
        TodayViewModel(
            repository: FakeStaffRepository(),
            session: FakeStaffSession(),
            profile: { .sample },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

public extension StaffEventsViewModel {
    static func preview() -> StaffEventsViewModel {
        StaffEventsViewModel(profile: { .sample }, now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() })
    }
}

public extension StaffEventViewModel {
    static func preview(eventId: String = "ev_play") -> StaffEventViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        return StaffEventViewModel(
            eventId: eventId,
            repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository),
            session: session,
            profile: { .sample },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

public extension RosterViewModel {
    static func preview() -> RosterViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        return RosterViewModel(
            eventId: "ev_play",
            title: "Obra de Navidad",
            repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository),
            session: session,
            profile: { .sample },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

public extension RosterEntryViewModel {
    static func preview() -> RosterEntryViewModel {
        RosterEntryViewModel(registration: RosterRegistration.samples[1], sessions: StaffAssignment.sample.sessions)
    }
}
