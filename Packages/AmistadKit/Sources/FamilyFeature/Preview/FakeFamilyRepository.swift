import AmistadCore
import Foundation

public extension Family {
    /// Daniel (yo, con cuenta), Ana (su esposa, sin cuenta) y sus hijos Mateo y Emma.
    static let sample = Family(id: "f_1", members: [
        Family.Member(
            person: FamilyMember(personId: "p_1", name: "Daniel Ramírez", role: .adult, relationship: .founder, birthDate: nil, isMe: true),
            hasAccount: true,
            invitation: nil
        ),
        Family.Member(
            person: FamilyMember(personId: "p_2", name: "Ana Torres", role: .adult, relationship: .spouse, birthDate: nil, isMe: false),
            hasAccount: false,
            invitation: nil
        ),
        Family.Member(
            person: FamilyMember(
                personId: "p_3", name: "Mateo", role: .child, relationship: .child,
                birthDate: CalendarDay(year: 2017, month: 3, day: 12), isMe: false
            ),
            hasAccount: false,
            invitation: nil
        ),
        Family.Member(
            person: FamilyMember(
                personId: "p_4", name: "Emma", role: .child, relationship: .child,
                birthDate: CalendarDay(year: 2025, month: 6, day: 2), isMe: false
            ),
            hasAccount: false,
            invitation: nil
        ),
    ])
}

public extension InvitationPreview {
    static let sample = InvitationPreview(
        inviterName: "Daniel Ramírez",
        invitedName: "Ana Torres",
        expiresAt: Date(timeIntervalSince1970: 1_797_000_000)
    )
}

/// Mi familia sin red, para vistas previas y pruebas: agrega, edita, quita, invita y acepta como la API (con sus
/// reglas principales), y guarda lo que se le pidió.
public actor FakeFamilyRepository: FamilyRepository {
    private var current: Family?
    private var error: AppError?
    private var preview: InvitationPreview?
    private var nextId = 100

    /// Lo que se agregó, en orden.
    public private(set) var added: [NewMember] = []
    /// Lo que se editó, en orden.
    public private(set) var updates: [(personId: String, changes: MemberChanges)] = []
    /// A quién se pidió quitar, en orden.
    public private(set) var removals: [String] = []
    /// A quién se invitó, en orden.
    public private(set) var invitations: [String] = []
    /// Las invitaciones que se cancelaron, en orden.
    public private(set) var cancellations: [String] = []
    public private(set) var leaves = 0
    public private(set) var familyRequests = 0
    /// Los tokens que se aceptaron, en orden.
    public private(set) var accepted: [String] = []
    /// Quitar a esta persona responde que tiene lugar en eventos.
    private var placesOf: [String: ActivePlaces] = [:]
    /// Lo que contesta salir.
    private var leaveOutcome: LeaveOutcome = .left
    /// Lo que contesta aceptar.
    private var acceptOutcome: AcceptOutcome?
    /// Las llaves de idempotencia que llegaron, en orden, con la operación.
    public private(set) var keys: [(operation: String, key: UUID)] = []
    /// Lo que se contestó con cada llave: con la misma, la misma respuesta sin volver a hacerlo (como la API).
    private var answers: [UUID: any Sendable] = [:]
    /// La siguiente operación se hace, pero su respuesta se pierde (sin conexión).
    private var losesNextAnswer = false

    /// - Parameter failing: si es `true`, todo falla sin conexión.
    public init(family: Family? = .sample, invitation: InvitationPreview? = .sample, failing: Bool = false) {
        current = family
        preview = invitation
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: AppError?) {
        self.error = error
    }

    /// Quitar a esta persona contesta que tiene lugar en eventos.
    public func setActivePlaces(_ places: ActivePlaces, of personId: String) {
        placesOf[personId] = places
    }

    public func setLeaveOutcome(_ outcome: LeaveOutcome) {
        leaveOutcome = outcome
    }

    public func setAcceptOutcome(_ outcome: AcceptOutcome) {
        acceptOutcome = outcome
    }

    /// La siguiente mutación se hace, pero su respuesta no llega.
    public func loseNextAnswer() {
        losesNextAnswer = true
    }

    /// Como la API: la misma llave contesta lo mismo sin hacerlo otra vez; la respuesta que se pierde ya se hizo.
    private func idempotent<Value: Sendable>(_ operation: String, _ key: UUID, _ body: () throws -> Value) throws -> Value {
        keys.append((operation, key))
        if let stored = answers[key] as? Value { return stored }
        let value = try body()
        answers[key] = value
        if losesNextAnswer {
            losesNextAnswer = false
            throw AppError(.offline)
        }
        return value
    }

    public func family() async throws -> Family? {
        familyRequests += 1
        if let error { throw error }
        return current
    }

    public func add(_ member: NewMember, idempotencyKey: UUID) async throws -> Family.Member {
        if let error { throw error }
        return try idempotent("add", idempotencyKey) { try addNow(member) }
    }

    private func addNow(_ member: NewMember) throws -> Family.Member {
        added.append(member)
        nextId += 1
        let new = Family.Member(
            person: FamilyMember(
                personId: "p_\(nextId)", name: member.name, role: member.role, relationship: member.relationship,
                birthDate: member.birthDate, isMe: false
            ),
            hasAccount: false,
            invitation: nil
        )
        if let family = current {
            current = family.with(members: family.members + [new])
        }
        return new
    }

    public func update(_ personId: String, changes: MemberChanges, idempotencyKey: UUID) async throws -> Family.Member {
        updates.append((personId, changes))
        if let error { throw error }
        return try idempotent("update", idempotencyKey) { try updateNow(personId, changes: changes) }
    }

    private func updateNow(_ personId: String, changes: MemberChanges) throws -> Family.Member {
        let member = try editable(personId)
        let person = member.person
        let role = changes.role ?? person.role
        let birthDate: CalendarDay?
        switch changes.birthDate {
        case .set(let day): birthDate = day
        case .clear: birthDate = nil
        case nil: birthDate = person.birthDate
        }
        let updated = Family.Member(
            person: FamilyMember(
                personId: personId, name: changes.name ?? person.name, role: role,
                relationship: changes.relationship ?? person.relationship, birthDate: birthDate, isMe: false
            ),
            hasAccount: false,
            // Hacerlo hijo cancela su invitación.
            invitation: role == .child ? nil : member.invitation
        )
        replace(updated)
        return updated
    }

    public func remove(_ personId: String, idempotencyKey: UUID) async throws -> MemberRemoval {
        removals.append(personId)
        if let error { throw error }
        return try idempotent("remove", idempotencyKey) { try removeNow(personId) }
    }

    private func removeNow(_ personId: String) throws -> MemberRemoval {
        _ = try editable(personId)
        if let places = placesOf[personId] { return .blocked(places) }
        if let family = current {
            current = family.with(members: family.members.filter { $0.personId != personId })
        }
        return .removed
    }

    public func invite(_ personId: String, idempotencyKey: UUID) async throws -> CreatedInvitation {
        invitations.append(personId)
        if let error { throw error }
        return try idempotent("invite", idempotencyKey) { try inviteNow(personId) }
    }

    private func inviteNow(_ personId: String) throws -> CreatedInvitation {
        let member = try editable(personId)
        guard member.person.role == .adult else {
            throw MemberRejected(fields: [.person: "Solo se invita a un adulto; un hijo no tiene cuenta."])
        }
        let invitation = Family.Invitation(id: "inv_\(invitations.count)", expiresAt: Date(timeIntervalSinceNow: 7 * 24 * 3600))
        replace(member.with(invitation: invitation))
        return CreatedInvitation(
            invitation: invitation,
            link: URL(string: "https://somosamistad.org/familia/invitacion/token-\(invitations.count)")!
        )
    }

    public func cancelInvitation(id: String) async throws -> InvitationCancellation {
        cancellations.append(id)
        if let error { throw error }
        if let member = current?.members.first(where: { $0.invitation?.id == id }) {
            replace(member.with(invitation: nil))
        }
        // Sin llave: se cancela, y la respuesta puede perderse igual.
        if losesNextAnswer {
            losesNextAnswer = false
            throw AppError(.offline)
        }
        return .cancelled
    }

    public func leave(idempotencyKey: UUID) async throws -> LeaveOutcome {
        leaves += 1
        if let error { throw error }
        return try idempotent("leave", idempotencyKey) { leaveNow() }
    }

    private func leaveNow() -> LeaveOutcome {
        if case .left = leaveOutcome, let me = current?.members.first(where: \.isMe) {
            current = Family(id: "f_solo", members: [me])
        }
        return leaveOutcome
    }

    public func invitation(token: String) async throws -> InvitationPreview? {
        if let error { throw error }
        return preview
    }

    public func accept(token: String, idempotencyKey: UUID) async throws -> AcceptOutcome {
        accepted.append(token)
        if let error { throw error }
        return try idempotent("accept", idempotencyKey) { acceptOutcome ?? .joined(.sample) }
    }

    /// Alguien de la familia sin cuenta que no soy yo, como lo pide la API.
    private func editable(_ personId: String) throws -> Family.Member {
        guard let member = current?.members.first(where: { $0.personId == personId }) else {
            throw AppError(.failed, code: "not_found")
        }
        if member.isMe {
            throw MemberRejected(fields: [.person: "Para cambiar tus datos usa tu perfil."])
        }
        if member.hasAccount {
            throw MemberRejected(fields: [.person: "Esa persona tiene cuenta: solo ella puede cambiar sus datos o salir de la familia."])
        }
        return member
    }

    private func replace(_ member: Family.Member) {
        guard let family = current else { return }
        current = family.with(members: family.members.map { $0.personId == member.personId ? member : $0 })
    }
}

/// Mis registros próximos fijos, para vistas previas y pruebas.
public actor FixedUpcomingRegistrations: UpcomingRegistrationsRepository {
    private let registrations: [MyRegistration]
    private var error: AppError?
    public private(set) var requests = 0

    public init(_ registrations: [MyRegistration] = []) {
        self.registrations = registrations
    }

    public func setFailure(_ error: AppError?) {
        self.error = error
    }

    public func upcomingRegistrations() async throws -> [MyRegistration] {
        requests += 1
        if let error { throw error }
        return registrations
    }
}

// MARK: - Vistas previas

public extension FamilyViewModel {
    /// «Mi familia» con la familia de ejemplo, con sesión.
    static func preview(_ scenario: PreviewScenario = .samples, sharing: Bool = true) -> FamilyViewModel {
        FamilyViewModel(
            repository: FakeFamilyRepository(family: scenario == .empty ? nil : .sample, failing: scenario == .offline),
            session: FixedSession(isSignedIn: true),
            changes: FamilyChangeCounter(),
            registrationChanges: RegistrationChangeCounter(),
            isSharingEnabled: { sharing }
        )
    }
}

public extension MemberFormViewModel {
    /// Agregar a alguien (sin `member`) o editar a Mateo.
    static func preview(editing: Bool = false) -> MemberFormViewModel {
        MemberFormViewModel(
            member: editing ? Family.sample.members[2] : nil,
            repository: FakeFamilyRepository(),
            session: FixedSession(isSignedIn: true),
            changes: FamilyChangeCounter()
        )
    }
}

public extension InvitationViewModel {
    /// «¿Eres tú?» con la invitación de ejemplo.
    static func preview(_ scenario: PreviewScenario = .samples, signedIn: Bool = false) -> InvitationViewModel {
        InvitationViewModel(
            token: "token",
            repository: FakeFamilyRepository(invitation: scenario == .empty ? nil : .sample, failing: scenario == .offline),
            session: FixedSession(isSignedIn: signedIn),
            changes: FamilyChangeCounter(),
            registrationChanges: RegistrationChangeCounter()
        )
    }
}
