import AmistadCore
import Foundation
import Observation

/// «Mi familia»: los adultos primero y luego los hijos; de cada quien, su nombre, su parentesco, su edad si hay
/// fecha, y si tiene cuenta o una invitación vigente.
///
/// - Agregar y editar a quien no tiene cuenta van en su hoja (`makeForm(for:)`); quitar, desde la de editar.
/// - Invitar a otro adulto (solo con `features.familySharing`): crea la invitación y abre la hoja de compartir del
///   sistema con el enlace (`sharing`). El enlace se entrega una sola vez: vive en `sharing` mientras la hoja está
///   abierta y se suelta al cerrarla (`shareClosed()`); no se guarda en ningún otro lado ni se escribe en registros.
///   Volver a invitar crea otro enlace y la API cancela el anterior; cancelar la invitación la apaga.
/// - Salir de la familia: los hijos y los registros se quedan en la familia donde se dieron de alta.
///
/// Todo lo que llega se muestra solo si la sesión es la misma con la que se pidió. Cada cambio avisa a
/// `FamilyChanges` (quien muestra la familia recarga) y, al salir, también a `RegistrationChanges`: cambia de quién
/// son los registros y los boletos.
@MainActor
@Observable
public final class FamilyViewModel {
    /// Un miembro, como se ve en la lista.
    public struct Row: Identifiable, Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            /// «Con cuenta».
            case account
            /// Un adulto sin cuenta ni invitación vigente: «Sin cuenta».
            case noAccount
            /// «Invitación enviada · vence el sábado 12 de diciembre».
            case invited(String)
            /// Un hijo: no puede tener cuenta.
            case none
        }

        public let id: String
        public let name: String
        /// «Tú», «Cónyuge · 34 años», «Hijo o hija · 9 años».
        public let detail: String?
        public let status: Status
        /// Se edita (y se quita) desde aquí: no tiene cuenta y no soy yo.
        public let isEditable: Bool
        /// Se ofrece invitarle (o volver a invitarle): un adulto sin cuenta, con la función encendida.
        public let canInvite: Bool
        /// Tiene invitación vigente: se ofrece cancelarla.
        public let isInvited: Bool
        /// Algo va en camino para esta persona: sus botones se apagan.
        public let isBusy: Bool
    }

    /// Algo que decir en una alerta.
    public struct Notice: Identifiable, Equatable, Sendable {
        public let title: String
        public let message: String

        public var id: String { title + message }
    }

    /// El enlace recién creado, para la hoja de compartir. Solo mientras está abierta.
    public struct InvitationLink: Identifiable, Equatable, Sendable {
        public let url: URL
        /// A quién se invita: «Ana Torres».
        public let name: String

        public var id: String { name }

        /// Lo que acompaña al enlace al compartirlo.
        public var message: String {
            "\(FamilyText.firstName(name)): te invito a unir tu cuenta a nuestra familia en la app de Amistad."
        }
    }

    /// Mi familia, si es de esta sesión; si no, cuenta como cargando.
    public var state: ViewState<Family> {
        guard session.isSignedIn, loadedGeneration == session.generation else { return .loading }
        return loadedState
    }

    /// Algo que decir: lo que pasó al invitar, cancelar o salir.
    public var notice: Notice?
    /// El enlace para la hoja de compartir; la vista lo vuelve `nil` al cerrarla (`shareClosed()`).
    public private(set) var sharing: InvitationLink?
    public private(set) var isLeaving = false

    private var loadedState: ViewState<Family> = .loading
    /// De qué sesión es `loadedState`.
    private var loadedGeneration: Int?
    /// Las personas con algo en camino (invitar, cancelar la invitación).
    private var busy: Set<String> = []
    private let repository: any FamilyRepository
    private let session: any SessionStatus
    private let changes: any FamilyChanges
    private let registrationChanges: any RegistrationChanges
    private let upcoming: (any UpcomingRegistrationsRepository)?
    private let isSharingEnabledNow: @MainActor () -> Bool
    private let now: @Sendable () -> Date
    /// Salí de la familia: lo guardado en el teléfono (los boletos) se ajusta a lo que ya no me toca.
    private let leftFamily: @MainActor (_ personId: String, _ generation: Int) async -> Void
    /// Las llaves de idempotencia de la familia (invitar, salir y lo que se haga en las hojas que abre).
    private let mutations: FamilyMutations

    /// - Parameters:
    ///   - changes: se avisa con cada cambio a la familia, y se vigila para recargar.
    ///   - registrationChanges: se avisa al salir de la familia: cambia de quién son los registros y los boletos.
    ///   - upcoming: mis registros próximos, para decir qué eventos impiden quitar a alguien.
    ///   - isSharingEnabled: si invitar a otro adulto está encendido (`features.familySharing`).
    ///   - now: la hora de ahora; las pruebas la fijan.
    ///   - leftFamily: se llama al salir de la familia, con mi persona y la sesión con que salí.
    ///   - mutations: las llaves de idempotencia de la familia, las mismas de las otras pantallas.
    public init(
        repository: any FamilyRepository,
        session: any SessionStatus,
        changes: any FamilyChanges,
        registrationChanges: any RegistrationChanges,
        upcoming: (any UpcomingRegistrationsRepository)? = nil,
        isSharingEnabled: @escaping @MainActor () -> Bool = { false },
        now: @escaping @Sendable () -> Date = { Date() },
        leftFamily: @escaping @MainActor (_ personId: String, _ generation: Int) async -> Void = { _, _ in },
        mutations: FamilyMutations = FamilyMutations()
    ) {
        self.leftFamily = leftFamily
        self.mutations = mutations
        self.repository = repository
        self.session = session
        self.changes = changes
        self.registrationChanges = registrationChanges
        self.upcoming = upcoming
        isSharingEnabledNow = isSharingEnabled
        self.now = now
    }

    /// Cambia al entrar o salir y con cada cambio a la familia: la pantalla vuelve a cargar.
    public var reloadKey: [Int] { [session.generation, changes.version] }

    /// Hay sesión: sin ella no hay familia que mostrar y la pantalla se cierra.
    public var isSignedIn: Bool { session.isSignedIn }

    /// Invitar a otro adulto está encendido.
    public var isSharingEnabled: Bool { isSharingEnabledNow() }

    // MARK: - Lo que se muestra

    /// Los adultos, en el orden de la familia (y quien la app no sabe si es adulto o hijo).
    public var adults: [Row] {
        rows.filter { $0.role != .child }.map(\.row)
    }

    /// Los hijos, en el orden de la familia.
    public var children: [Row] {
        rows.filter { $0.role == .child }.map(\.row)
    }

    /// Hay alguien más en la familia: salir tiene sentido (sola, la API no cambia nada).
    public var canLeave: Bool {
        (state.value?.members.count ?? 0) > 1 && !isLeaving
    }

    /// Un adulto sin cuenta de la familia: «Ana ya aparece en tus registros. Si la invitas…». `nil` si no hay o si
    /// invitar está apagado.
    public var inviteHint: String? {
        guard isSharingEnabled, let member = state.value?.members.first(where: { $0.isInvitable && invitation(of: $0) == nil }) else {
            return nil
        }
        let name = FamilyText.firstName(member.name)
        return "\(name) ya aparece en tus registros. Si le invitas, también verá los boletos en su teléfono y podrá inscribir a la familia."
    }

    private var rows: [(role: FamilyMember.Role, row: Row)] {
        guard let family = state.value else { return [] }
        let today = CalendarDay(now())
        return family.members.map { member in
            let person = member.person
            var parts: [String] = []
            if member.isMe {
                parts.append("Tú")
            } else if let title = person.relationship.title {
                parts.append(title)
            }
            if let birthDate = person.birthDate {
                parts.append(FamilyText.age(birthDate, today: today))
            }
            let invitation = invitation(of: member)
            let status: Row.Status
            if member.hasAccount {
                status = .account
            } else if let invitation {
                status = .invited(FamilyText.invitationSent(expiresAt: invitation.expiresAt))
            } else {
                status = person.role == .child ? .none : .noAccount
            }
            let row = Row(
                id: member.personId,
                name: person.name,
                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                status: status,
                isEditable: member.isEditable,
                canInvite: isSharingEnabled && member.isInvitable,
                isInvited: member.isInvitable && invitation != nil,
                isBusy: busy.contains(member.personId)
            )
            return (person.role, row)
        }
    }

    /// La invitación de alguien, si sigue vigente ahora.
    private func invitation(of member: Family.Member) -> Family.Invitation? {
        member.invitation.flatMap { $0.expiresAt > now() ? $0 : nil }
    }

    // MARK: - Cargar

    /// Al aparecer y cada vez que cambia `reloadKey`. Lo que ya se ve se queda mientras llega lo nuevo.
    public func load() async {
        guard session.isSignedIn else { return }
        let generation = session.generation
        let version = changes.version
        if loadedGeneration != generation {
            loadedState = .loading
            loadedGeneration = generation
        }
        loadedState.startLoading()
        do {
            let family = try await repository.family()
            // De otra sesión, o pedida antes de un cambio: ya viene lo nuevo.
            guard session.generation == generation, changes.version == version else { return }
            loadedState = family.map(ViewState.loaded) ?? .empty
        } catch {
            // Cancelada (se fue de la pantalla): no es un error; al volver se pide de nuevo.
            guard session.generation == generation, changes.version == version, !isCancellation(error) else { return }
            loadedState.fail(with: error)
        }
    }

    // MARK: - Agregar y editar

    /// La hoja para agregar a alguien (`nil`) o editar a quien no tiene cuenta. Al guardar o quitar, la lista se
    /// actualiza sin esperar a recargar. La hoja solo avisa con la sesión con que se abrió.
    public func makeForm(for personId: String? = nil) -> MemberFormViewModel? {
        let member = personId.flatMap { id in state.value?.members.first { $0.personId == id } }
        if personId != nil, member?.isEditable != true { return nil }
        return MemberFormViewModel(
            member: member,
            repository: repository,
            session: session,
            changes: changes,
            upcoming: upcoming,
            now: now,
            saved: { [weak self] saved in self?.saved(saved) },
            removed: { [weak self] personId in self?.removed(personId) },
            mutations: mutations
        )
    }

    private func saved(_ member: Family.Member) {
        guard let family = loadedState.value else { return }
        if family.members.contains(where: { $0.personId == member.personId }) {
            loadedState = .loaded(family.with(members: family.members.map { $0.personId == member.personId ? member : $0 }))
        } else {
            // Al final: la lista separa adultos e hijos, cada grupo en orden de alta.
            loadedState = .loaded(family.with(members: family.members + [member]))
        }
    }

    private func removed(_ personId: String) {
        guard let family = loadedState.value else { return }
        loadedState = .loaded(family.with(members: family.members.filter { $0.personId != personId }))
    }

    // MARK: - Invitar

    /// «Invitar» o «Volver a invitar» (la vista avisa antes que el enlace anterior deja de servir): crea la
    /// invitación y abre la hoja de compartir con el enlace. Un segundo toque mientras va la primera no crea otra.
    public func invite(_ personId: String) async {
        guard isSharingEnabled, sharing == nil, !busy.contains(personId),
              let member = state.value?.members.first(where: { $0.personId == personId }), member.isInvitable else { return }
        let generation = session.generation
        busy.insert(personId)
        defer { busy.remove(personId) }
        do {
            let created = try await mutations.run(.invite(personId: personId)) { [repository] key in
                try await repository.invite(personId, idempotencyKey: key)
            }
            guard session.generation == generation else { return }
            replace(personId) { $0.with(invitation: created.invitation) }
            changes.record()
            sharing = InvitationLink(url: created.link, name: member.name)
        } catch {
            guard session.generation == generation else { return }
            notice = Notice(title: "No se pudo crear la invitación", message: Self.inviteFailure(error))
        }
    }

    /// Se cerró la hoja de compartir: el enlace se suelta. Para compartirlo otra vez hay que volver a invitar (con
    /// otro enlace).
    public func shareClosed() {
        sharing = nil
    }

    /// «Cancelar invitación»: el enlace deja de servir.
    public func cancelInvitation(_ personId: String) async {
        guard !busy.contains(personId), let member = state.value?.members.first(where: { $0.personId == personId }),
              let invitation = member.invitation else { return }
        let generation = session.generation
        busy.insert(personId)
        defer { busy.remove(personId) }
        do {
            // Intentarlo, llegue o no, gasta la llave de una invitación sin respuesta: invitar otra vez es otra
            // invitación (con la misma llave, la API contestaría la cancelada).
            let id = invitation.id
            let result = try await mutations.runWithoutKey(.cancelInvitation(personId: personId)) { [repository] in
                try await repository.cancelInvitation(id: id)
            }
            guard session.generation == generation else { return }
            switch result {
            case .cancelled:
                replace(personId) { $0.with(invitation: nil) }
            case .alreadyUsed(let message):
                // Ya unió su cuenta: al recargar se ve con cuenta.
                notice = Notice(
                    title: "Esa invitación ya se usó",
                    message: message.isEmpty ? "\(FamilyText.firstName(member.name)) ya unió su cuenta a la familia." : message
                )
            }
            changes.record()
        } catch {
            guard session.generation == generation else { return }
            let appError = AppError(error)
            if appError.code == "not_found" {
                // Ya no está en mi familia: lo que se ve está viejo.
                changes.record()
            }
            notice = Notice(
                title: "No se pudo cancelar la invitación",
                message: appError.code == "not_found"
                    ? "Esa invitación ya no está en tu familia."
                    : FamilyText.failure(appError, doing: "cancelar la invitación")
            )
        }
    }

    static func inviteFailure(_ error: any Error) -> String {
        if let rejected = error as? MemberRejected, let message = rejected.fields[.person] ?? rejected.fields.values.first {
            return message
        }
        let appError = AppError(error)
        switch appError.code {
        case "feature_disabled": return "Invitar a la familia no está disponible por ahora."
        case "not_found": return "Esa persona ya no está en tu familia."
        case "permission_denied": return "Solo un adulto de la familia puede invitar."
        default: return FamilyText.failure(appError, doing: "crear la invitación")
        }
    }

    private func replace(_ personId: String, _ change: (Family.Member) -> Family.Member) {
        guard let family = loadedState.value else { return }
        loadedState = .loaded(family.with(members: family.members.map { $0.personId == personId ? change($0) : $0 }))
    }

    // MARK: - Salir

    /// Lo que se explica antes de salir.
    public static let leaveTitle = "¿Salir de la familia?"
    public static let leaveMessage = "Tu cuenta sigue igual y quedas en una familia propia. Se van contigo los registros donde "
        + "la única persona con lugar eres tú y tus lugares en lista de espera para una persona. Los hijos, los demás familiares "
        + "y los registros con más personas, también los que hiciste tú, se quedan en esta familia: dejas de verlos y de ver sus "
        + "boletos, y ya no puedes pagarlos ni cancelarlos. Avisamos a los demás adultos. Para volver, pide otra invitación."

    /// «Salir de la familia», ya confirmado.
    public func leave() async {
        guard canLeave else { return }
        let generation = session.generation
        isLeaving = true
        defer { isLeaving = false }
        do {
            let outcome = try await mutations.run(.leave) { [repository] key in try await repository.leave(idempotencyKey: key) }
            guard session.generation == generation else { return }
            switch outcome {
            case .left:
                // Los boletos guardados de los registros que se quedaron ya no son míos.
                if let me = loadedState.value?.members.first(where: \.isMe) {
                    await leftFamily(me.personId, generation)
                    guard session.generation == generation else { return }
                }
                // Ya no es esta familia: se ve cargando hasta que llegue la nueva.
                loadedState = .loading
                changes.record()
                registrationChanges.record()
                notice = Notice(
                    title: "Saliste de la familia",
                    message: "Tu cuenta quedó en una familia propia, con los registros donde solo vas tú. Los demás se quedaron en la familia."
                )
            case .lastAdult(let message):
                notice = Notice(
                    title: "Todavía no puedes salir",
                    message: message.isEmpty
                        ? "Eres el único adulto con cuenta en tu familia. Invita a otro adulto o quita a los demás miembros antes de salir."
                        : message
                )
            }
        } catch {
            guard session.generation == generation else { return }
            notice = Notice(title: "No se pudo salir de la familia", message: FamilyText.failure(AppError(error), doing: "salir de la familia"))
        }
    }
}
