import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Un reloj que la prueba mueve.
final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ value: Date) { self.value = value }

    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// Mis permisos, que la prueba cambia (lo que la entrada daría en cada momento).
@MainActor
final class ProfileBox {
    var value: StaffProfile?

    init(_ value: StaffProfile?) { self.value = value }
}

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

/// Le da tiempo a otra tarea de hacer lo que haría (para comprobar que no lo hizo).
func settle() async {
    for _ in 0 ..< 200 { await Task.yield() }
}

/// El 12 de diciembre de 2026 a mediodía en la iglesia.
let december12 = CalendarDay(year: 2026, month: 12, day: 12).date ?? Date()

/// Un registro de prueba.
func registration(
    _ id: String,
    _ name: String = "Ana Torres",
    status: RegistrationStatus = .confirmed,
    phone: String? = nil,
    attendees: [RosterAttendee]? = nil,
    payment: StaffPaymentState = .paid,
    due: Int = 0,
    sessionId: String? = nil
) -> RosterRegistration {
    RosterRegistration(
        id: id,
        status: status,
        sessionId: sessionId,
        contactName: name,
        phoneLast4: phone,
        paymentState: payment,
        amountDueCents: due,
        attendees: attendees ?? [RosterAttendee(id: "\(id)_a", name: name, isActive: true)],
        tickets: [RosterTicket(id: "\(id)_t", kind: .ticket, status: .active, codeHash: "hash-\(id)", attendeeId: nil)],
        checkins: [],
        credentials: []
    )
}

/// Un permiso de prueba.
func grant(
    _ permission: StaffPermission,
    id: String = UUID().uuidString,
    dayId: String? = nil,
    sessionId: String? = nil,
    expiresAt: Date? = nil
) -> StaffGrant {
    StaffGrant(id: id, permission: permission, dayId: dayId, sessionId: sessionId, expiresAt: expiresAt, grantedBy: "Laura Méndez")
}

/// Un evento de prueba, el 12 de diciembre.
func staffEvent(_ id: String = "ev_1", grants: [StaffGrant], startsOn: CalendarDay = CalendarDay(year: 2026, month: 12, day: 12), endsOn: CalendarDay? = nil) -> StaffEvent {
    StaffEvent(id: id, title: LocalizedText(es: "Obra de Navidad"), startsOn: startsOn, endsOn: endsOn ?? startsOn, grants: grants)
}

/// Mis permisos de prueba.
func profile(_ events: [StaffEvent], requests: [StaffAccessRequest] = []) -> StaffProfile {
    StaffProfile(personId: "p_1", name: "Daniel Ramírez", events: events, accessRequests: requests, ticketKeys: [
        TicketKey(keyId: "k1", algorithm: "Ed25519", publicKey: "AAAA", pem: "PEM", isCurrent: true),
    ])
}

/// Una página de la lista, para una respuesta de la compuerta.
func page(
    _ registrations: [RosterRegistration], next: String? = nil, serverTime: Date = Date(timeIntervalSince1970: 1_000), total: Int? = nil
) -> RosterPage {
    RosterPage(registrations: registrations, endCursor: next, hasNextPage: next != nil, serverTime: serverTime, totalCount: total)
}

/// La lista por páginas, que contesta cuando la prueba quiere; guarda lo que se le pidió.
final class GatedRoster: RosterRepository, Sendable {
    let pages = Gate<RosterPage>()
    let log = RequestLog()

    func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage {
        await log.add(eventId: eventId, first: first, after: cursor, since: since)
        return try await pages.wait()
    }
}

/// Un almacén de listas que contesta cuando la prueba quiere (para cambiar la sesión a media lectura).
final class GatedRosterStore: RosterStore, Sendable {
    let loads = Gate<StoredRoster?>()

    func load(eventId: String) async -> StoredRoster? { (try? await loads.wait()) ?? nil }
    func save(_ roster: StoredRoster) async -> Bool { true }
    func remove(eventId: String) async -> Bool { true }
    func eventIds() async -> [String] { [] }
    func retryRemovals() async -> Bool { true }
}

/// Un almacén de listas cuyo guardado termina cuando la prueba quiere (para borrar a media escritura).
actor SlowSaveStore: RosterStore {
    nonisolated let saves = Gate<Bool>()
    private var rosters: [String: StoredRoster] = [:]

    func load(eventId: String) async -> StoredRoster? { rosters[eventId] }
    func save(_ roster: StoredRoster) async -> Bool {
        _ = try? await saves.wait()
        rosters[roster.eventId] = roster
        return true
    }
    func remove(eventId: String) async -> Bool {
        rosters[eventId] = nil
        return true
    }
    func eventIds() async -> [String] { rosters.keys.sorted() }
    func retryRemovals() async -> Bool { true }
}

/// Los mismos permisos (eventos y permisos por id), sin contar la hora contra la que se comparan.
func samePermissions(_ profile: StaffProfile?, _ other: StaffProfile) -> Bool {
    guard let profile else { return false }
    return profile.personId == other.personId
        && profile.events.map { $0.grants.map(\.id) } == other.events.map { $0.grants.map(\.id) }
        && profile.events.map(\.id) == other.events.map(\.id)
        && profile.ticketKeys == other.ticketKeys
}

/// Lo que se pidió de la lista, en orden.
actor RequestLog {
    struct Request: Equatable {
        let eventId: String
        let first: Int
        let after: String?
        let since: Date?
    }

    private(set) var requests: [Request] = []

    func add(eventId: String, first: Int, after: String?, since: Date?) {
        requests.append(Request(eventId: eventId, first: first, after: after, since: since))
    }
}

/// Cuántas veces se pidió cada operación.
actor CallLog {
    private var counts: [String: Int] = [:]

    func add(_ name: String) { counts[name, default: 0] += 1 }
    func count(_ name: String) -> Int { counts[name] ?? 0 }
}

/// Servidores con respuestas que suelta la prueba. Cuenta lo que se pidió (`calls`), para ver que un segundo toque
/// no pide otra.
final class GatedStaff: StaffRepository, Sendable {
    let me = Gate<StaffProfile>()
    let assignments = Gate<[StaffAssignment]>()
    let event = Gate<StaffAssignment>()
    let request = Gate<StaffAccessRequest>()
    let search = Gate<[RosterRegistration]>()
    let calls = CallLog()

    func me() async throws -> StaffProfile { await calls.add("me"); return try await me.wait() }
    func assignments(on date: CalendarDay) async throws -> [StaffAssignment] {
        await calls.add("assignments")
        return try await assignments.wait()
    }
    func event(id: String) async throws -> StaffAssignment {
        await calls.add("event")
        return try await event.wait()
    }
    func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        await calls.add("request")
        return try await request.wait()
    }
    func search(eventId: String, query: String) async throws -> [RosterRegistration] {
        await calls.add("search")
        return try await search.wait()
    }
}
