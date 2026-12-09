import AmistadCore
import Foundation
import Observation

/// Agregar a alguien sin cuenta a mi familia, o corregir sus datos: nombre, adulto o hijo, parentesco y fecha de
/// nacimiento (obligatoria para un hijo; sin fechas futuras ni antes de 1900). Al editar, también quitarlo.
///
/// - Se revisa aquí con las mismas reglas y los mismos textos que la API; lo que la API rechace igual se muestra
///   junto a su dato (`problems`), y lo que es de la persona entera (tiene cuenta, soy yo) arriba (`problem`).
/// - Editar manda solo lo que cambió.
/// - Quitar: si tiene lugar en eventos que no han terminado, la API no deja (`blocked`): se dice qué eventos y se
///   lleva a ellos.
/// - El botón se apaga mientras se manda. Ninguna de estas operaciones pide `Idempotency-Key`.
/// - Lo que llega con otra sesión no se muestra.
@MainActor
@Observable
public final class MemberFormViewModel: Identifiable {
    /// Por qué no se pudo quitar a alguien: el texto de la API y los lugares que lo impiden.
    public struct Blocked: Equatable, Sendable {
        /// Un lugar que lo impide, con a dónde lleva.
        public struct Place: Identifiable, Equatable, Sendable {
            public enum Target: Equatable, Sendable {
                /// Un registro: su detalle, donde se cancela.
                case registration(String)
                /// La lista de espera: «Mis eventos», donde se sale de la lista.
                case myEvents
            }

            public let id: String
            /// «Obra de Navidad», «Un registro», «1 lugar en lista de espera».
            public let title: String
            public let target: Target
        }

        public let message: String
        public let places: [Place]
    }

    /// Los parentescos que se pueden elegir (`self` es solo de quien creó la familia).
    public static let relationships: [FamilyMember.Relationship] = [.spouse, .child, .parent, .sibling, .relative, .other]
    /// El día más viejo que la API acepta.
    public static let earliestBirthDate = CalendarDay(year: 1900, month: 1, day: 1)

    public var name: String {
        didSet { problems[.name] = nil }
    }
    public var role: FamilyMember.Role {
        didSet {
            problems[.role] = nil
            problems[.birthDate] = nil
        }
    }
    public var relationship: FamilyMember.Relationship {
        didSet { problems[.relationship] = nil }
    }
    public var birthDate: CalendarDay? {
        didSet { problems[.birthDate] = nil }
    }

    /// Lo que está mal, por dato: de la revisión de aquí o de la API.
    public private(set) var problems: [MemberField: String] = [:]
    /// Lo que no es de un dato: la persona entera, o la red.
    public private(set) var problem: String?
    public private(set) var isSaving = false
    public private(set) var isRemoving = false
    /// No se pudo quitar: por qué y qué lo impide.
    public private(set) var blocked: Blocked?
    /// Se guardó o se quitó: la hoja se cierra.
    public private(set) var isDone = false

    private let original: Family.Member?
    private let repository: any FamilyRepository
    private let session: any SessionStatus
    private let changes: any FamilyChanges
    private let upcoming: (any UpcomingRegistrationsRepository)?
    private let now: @Sendable () -> Date
    private let generation: Int
    private let saved: @MainActor (Family.Member) -> Void
    private let removed: @MainActor (String) -> Void

    /// - Parameters:
    ///   - member: a quién se edita; `nil` para agregar a alguien.
    ///   - upcoming: mis registros próximos, para decir qué eventos impiden quitarlo.
    ///   - saved: se guardó: cómo quedó la persona (la nueva, al agregar).
    ///   - removed: se quitó a la persona.
    /// Agregar, editar y quitar con su `Idempotency-Key`: un reintento tras una falla sin respuesta no lo hace dos veces.
    private let addMember: FamilyMutation<NewMember>
    private let updateMember: FamilyMutation<MemberUpdate>
    private let removeMember: FamilyMutation<String>

    private struct MemberUpdate: Equatable {
        let personId: String
        let changes: MemberChanges
    }

    /// - Parameter makeKey: cómo se crea cada llave de idempotencia; las pruebas las fijan.
    public init(
        member: Family.Member? = nil,
        repository: any FamilyRepository,
        session: any SessionStatus,
        changes: any FamilyChanges,
        upcoming: (any UpcomingRegistrationsRepository)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        saved: @escaping @MainActor (Family.Member) -> Void = { _ in },
        removed: @escaping @MainActor (String) -> Void = { _ in },
        makeKey: @escaping () -> UUID = { UUID() }
    ) {
        original = member
        addMember = FamilyMutation(makeKey: makeKey)
        updateMember = FamilyMutation(makeKey: makeKey)
        removeMember = FamilyMutation(makeKey: makeKey)
        self.repository = repository
        self.session = session
        self.changes = changes
        self.upcoming = upcoming
        self.now = now
        self.saved = saved
        self.removed = removed
        generation = session.generation
        name = member?.name ?? ""
        // Al agregar, lo más común: un hijo.
        role = member?.person.role ?? .child
        relationship = member?.person.relationship ?? .child
        birthDate = member?.person.birthDate
    }

    public var isEditing: Bool { original != nil }

    /// «Agregar a alguien» o «Editar a Mateo».
    public var title: String {
        original.map { "Editar a \(FamilyText.firstName($0.name))" } ?? "Agregar a alguien"
    }

    public var saveTitle: String { isEditing ? "Guardar" : "Agregar" }

    /// Hoy, en la hora de la iglesia: la fecha de nacimiento más nueva que se puede elegir.
    public var today: CalendarDay { CalendarDay(now()) }

    /// La fecha de nacimiento es obligatoria: es un hijo.
    public var needsBirthDate: Bool { role == .child }

    /// La sesión cambió desde que se abrió la hoja: ya no se puede seguir aquí.
    public var sessionChanged: Bool {
        !session.isSignedIn || session.generation != generation
    }

    /// Al editar, lo que cambió (el nombre, sin espacios a los lados). Un dato que la app no conoce y no se tocó no
    /// se manda.
    public var changesToSend: MemberChanges {
        guard let original else { return MemberChanges() }
        let person = original.person
        var changes = MemberChanges()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != person.name { changes.name = trimmed }
        if role != person.role, role != .unknown { changes.role = role }
        if relationship != person.relationship, relationship != .unknown, relationship != .founder {
            changes.relationship = relationship
        }
        if birthDate != person.birthDate {
            changes.birthDate = birthDate.map(MemberChanges.Edit.set) ?? .clear
        }
        return changes
    }

    public var hasChanges: Bool { !isEditing || !changesToSend.isEmpty }

    /// Se puede mandar: con la sesión de cuando se abrió, sin otra petición en camino, y (al editar) con cambios.
    public var canSave: Bool {
        hasChanges && !isSaving && !isRemoving && !isDone && !sessionChanged
    }

    public var canRemove: Bool {
        isEditing && !isSaving && !isRemoving && !isDone && !sessionChanged
    }

    /// Lo que está mal según las reglas de la API, con sus mismos textos.
    static func problems(
        name: String,
        role: FamilyMember.Role,
        relationship: FamilyMember.Relationship,
        birthDate: CalendarDay?,
        today: CalendarDay,
        checkRole: Bool = true,
        checkRelationship: Bool = true
    ) -> [MemberField: String] {
        var problems: [MemberField: String] = [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            problems[.name] = "Escribe el nombre."
        } else if trimmed.utf16.count > 200 {
            // La API cuenta como JavaScript: unidades UTF-16.
            problems[.name] = "El nombre es demasiado largo."
        }
        if checkRole, role == .unknown {
            problems[.role] = "Elige adulto o hijo."
        }
        if checkRelationship, relationship == .unknown || relationship == .founder {
            problems[.relationship] = "Elige el parentesco."
        }
        if let birthDate {
            if birthDate > today || birthDate < earliestBirthDate {
                problems[.birthDate] = "La fecha de nacimiento no es válida."
            }
        } else if role == .child {
            problems[.birthDate] = "La fecha de nacimiento es obligatoria para un hijo."
        }
        return problems
    }

    /// «Agregar» o «Guardar». Un segundo toque mientras va el primero no manda otro.
    public func save() async {
        guard canSave else { return }
        problem = nil
        // Al editar, un dato que la app no conoce y no se tocó no se revisa: se queda como está.
        problems = Self.problems(
            name: name,
            role: role,
            relationship: relationship,
            birthDate: birthDate,
            today: today,
            checkRole: !isEditing || role != original?.person.role,
            checkRelationship: !isEditing || relationship != original?.person.relationship
        )
        guard problems.isEmpty else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let member: Family.Member
            if let original {
                let update = MemberUpdate(personId: original.personId, changes: changesToSend)
                member = try await updateMember(update) { [repository] key in
                    try await repository.update(update.personId, changes: update.changes, idempotencyKey: key)
                }
            } else {
                let new = NewMember(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    role: role,
                    relationship: relationship,
                    birthDate: birthDate
                )
                member = try await addMember(new) { [repository] key in try await repository.add(new, idempotencyKey: key) }
            }
            guard !sessionChanged else { return }
            isDone = true
            changes.record()
            saved(member)
        } catch {
            guard !sessionChanged else { return }
            show(error, doing: isEditing ? "guardar los cambios" : "agregar a esta persona")
        }
    }

    /// «Quitar de la familia», ya confirmado.
    public func remove() async {
        guard canRemove, let original else { return }
        problem = nil
        blocked = nil
        isRemoving = true
        defer { isRemoving = false }
        do {
            let personId = original.personId
            switch try await removeMember(personId, { [repository] key in try await repository.remove(personId, idempotencyKey: key) }) {
            case .removed:
                guard !sessionChanged else { return }
                isDone = true
                changes.record()
                removed(original.personId)
            case .blocked(let places):
                guard !sessionChanged else { return }
                let described = await describe(places)
                guard !sessionChanged else { return }
                blocked = described
            }
        } catch {
            guard !sessionChanged else { return }
            if AppError(error).code == "not_found" {
                // Ya no está en mi familia (alguien más la quitó): lo que se ve está viejo.
                changes.record()
                problem = "Esa persona ya no está en tu familia."
                return
            }
            show(error, doing: "quitar a esta persona")
        }
    }

    /// Los lugares que impiden quitarlo, con el nombre de su evento si se puede saber (de mis registros próximos).
    private func describe(_ places: ActivePlaces) async -> Blocked {
        var titles: [String: String] = [:]
        if !places.registrationIds.isEmpty, let upcoming,
           let registrations = try? await upcoming.upcomingRegistrations() {
            for registration in registrations {
                let title = registration.event.title.localized
                if !title.isEmpty { titles[registration.id] = title }
            }
        }
        var rows = places.registrationIds.map { id in
            Blocked.Place(id: id, title: titles[id] ?? "Un registro", target: .registration(id))
        }
        let waiting = places.waitlistEntryIds.count
        if waiting > 0 {
            rows.append(Blocked.Place(
                id: "waitlist",
                title: waiting == 1 ? "1 lugar en lista de espera" : "\(waiting) lugares en lista de espera",
                target: .myEvents
            ))
        }
        let message = places.message.isEmpty
            ? "Esa persona tiene lugar en eventos próximos. Cancela su lugar antes de quitarla de la familia."
            : places.message
        return Blocked(message: message, places: rows)
    }

    private func show(_ error: any Error, doing what: String) {
        if let rejected = error as? MemberRejected {
            for (field, message) in rejected.fields where field != .person {
                problems[field] = message
            }
            problem = rejected.fields[.person]
            return
        }
        let appError = AppError(error)
        switch appError.code {
        case "not_found": problem = isEditing ? "Esa persona ya no está en tu familia." : "Tu cuenta todavía no tiene familia."
        case "permission_denied": problem = "Solo un adulto de la familia puede cambiarla."
        default: problem = FamilyText.failure(appError, doing: what)
        }
    }
}
