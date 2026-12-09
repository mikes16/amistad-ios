import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import FamilyFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

/// Espera (con tope) a que se cumpla algo que pasa en otra tarea; si no, la prueba falla.
@MainActor
func eventually(_ what: Comment, _ condition: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await condition()) {
        if ContinuousClock.now > deadline {
            Issue.record("No pasó: \(what)", sourceLocation: sourceLocation)
            return
        }
        await Task.yield()
    }
}

/// Le da tiempo a otra tarea de hacer lo que haría (para comprobar que no lo hizo).
func settle() async {
    for _ in 0 ..< 200 { await Task.yield() }
}

/// Un miembro de prueba.
func member(
    _ id: String,
    _ name: String,
    role: FamilyMember.Role = .adult,
    relationship: FamilyMember.Relationship = .spouse,
    birthDate: CalendarDay? = nil,
    isMe: Bool = false,
    hasAccount: Bool = false,
    invitation: Family.Invitation? = nil
) -> Family.Member {
    Family.Member(
        person: FamilyMember(personId: id, name: name, role: role, relationship: relationship, birthDate: birthDate, isMe: isMe),
        hasAccount: hasAccount,
        invitation: invitation
    )
}

/// Cuántas veces se pidió cada operación.
actor CallLog {
    private var counts: [String: Int] = [:]

    func add(_ name: String) { counts[name, default: 0] += 1 }
    func count(_ name: String) -> Int { counts[name] ?? 0 }
}

/// Un repositorio que contesta cuando la prueba quiere: cada operación espera en su `Gate`. Para ver qué pasa si la
/// sesión cambia mientras espera, o si llega una respuesta vieja. Cuenta lo que se pidió (`calls`), para ver que un
/// segundo toque no pide otra.
final class GatedFamily: FamilyRepository, Sendable {
    let family = Gate<Family?>()
    let add = Gate<Family.Member>()
    let update = Gate<Family.Member>()
    let remove = Gate<MemberRemoval>()
    let invite = Gate<CreatedInvitation>()
    let cancel = Gate<InvitationCancellation>()
    let leave = Gate<LeaveOutcome>()
    let preview = Gate<InvitationPreview?>()
    let accept = Gate<AcceptOutcome>()
    let calls = CallLog()

    func family() async throws -> Family? { try await family.wait() }
    func add(_ member: NewMember, idempotencyKey: UUID) async throws -> Family.Member { await calls.add("add"); return try await add.wait() }
    func update(_ personId: String, changes: MemberChanges, idempotencyKey: UUID) async throws -> Family.Member {
        await calls.add("update")
        return try await update.wait()
    }
    func remove(_ personId: String, idempotencyKey: UUID) async throws -> MemberRemoval { await calls.add("remove"); return try await remove.wait() }
    func invite(_ personId: String, idempotencyKey: UUID) async throws -> CreatedInvitation { await calls.add("invite"); return try await invite.wait() }
    func cancelInvitation(id: String) async throws -> InvitationCancellation { await calls.add("cancel"); return try await cancel.wait() }
    func leave(idempotencyKey: UUID) async throws -> LeaveOutcome { await calls.add("leave"); return try await leave.wait() }
    func invitation(token: String) async throws -> InvitationPreview? { try await preview.wait() }
    func accept(token: String, idempotencyKey: UUID) async throws -> AcceptOutcome { await calls.add("accept"); return try await accept.wait() }
}

/// Mis registros próximos que contestan cuando la prueba quiere.
final class GatedUpcoming: UpcomingRegistrationsRepository, Sendable {
    let registrations = Gate<[MyRegistration]>()

    func upcomingRegistrations() async throws -> [MyRegistration] { try await registrations.wait() }
}

/// Un registro próximo de un evento, para nombrar lo que impide quitar a alguien.
func upcoming(_ id: String, event title: String) -> MyRegistration {
    MyRegistration(
        id: id,
        status: .confirmed,
        balanceDue: 0,
        event: RegisteredEvent(
            id: "ev_\(id)",
            title: LocalizedText(es: title),
            startsOn: CalendarDay(year: 2026, month: 12, day: 12),
            endsOn: CalendarDay(year: 2026, month: 12, day: 12),
            cancelled: false
        ),
        tickets: [],
        payBy: nil,
        holdExpiresAt: nil,
        sessionId: nil,
        attendees: []
    )
}

/// El 8 de diciembre de 2026 a mediodía en la iglesia.
let december8: @Sendable () -> Date = { CalendarDay(year: 2026, month: 12, day: 8).date ?? Date() }

/// Una vigencia que no ha pasado el 8 de diciembre de 2026.
let nextWeek = CalendarDay(year: 2026, month: 12, day: 15).date ?? Date.distantFuture

/// Llaves de idempotencia fijas, en orden: 00000000-0000-0000-0000-000000000001, …02…
final class FamilyKeys: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> UUID {
        lock.withLock {
            count += 1
            return Self.key(count)
        }
    }

    static func key(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }
}
