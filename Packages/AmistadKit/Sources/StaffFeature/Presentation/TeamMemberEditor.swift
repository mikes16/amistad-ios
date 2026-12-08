import AmistadCore
import Foundation
import Observation

/// Los permisos de una persona del equipo, como conjunto: los que puedo cambiar se editan, se agregan o se quitan, y al
/// guardar se manda el conjunto completo (`staffSetPermissions`). Lo que no puedo cambiar (Coordinación, fuera de mi
/// alcance) se ve aparte y no se manda: la API lo deja como está.
///
/// Las reglas de la API, antes de mandar: nunca Coordinación (no se ofrece), solo dentro de mi alcance (los alcances
/// que se ofrecen son los de mi Coordinación), sin repetir uno, y el vencimiento no puede pasar del de mi Coordinación
/// (si la mía vence, el permiso tiene que vencer, a más tardar ese día). Un permiso que ya venció se ve marcado: se le
/// da otra fecha o se quita. Lo que la API no acepte se muestra junto al permiso que marca.
@MainActor
@Observable
public final class TeamMemberEditor: Identifiable {
    /// Qué alcanza un permiso.
    public enum Scope: Hashable, Sendable {
        case event
        case day(String)
        case session(String)

        var sessionId: String? { if case .session(let id) = self { id } else { nil } }
        var dayId: String? { if case .day(let id) = self { id } else { nil } }
    }

    /// Un alcance para elegir.
    public struct ScopeOption: Identifiable, Hashable, Sendable {
        public let scope: Scope
        public let title: String
        public var id: Scope { scope }
    }

    /// Un permiso como se edita.
    public struct Draft: Identifiable, Equatable, Sendable {
        public let id: Int
        public var permission: StaffPermission
        public var scope: Scope
        /// Vence.
        public var expires: Bool
        public var expiresAt: Date
        /// Lo que no se acepta de este permiso.
        public var error: String?
    }

    public let eventId: String
    public let member: TeamMember
    public var drafts: [Draft]
    /// Lo que no puedo cambiar, solo para ver.
    public let readOnly: [TeamGrant]
    public let scopeOptions: [ScopeOption]
    /// Los permisos que se pueden dar: nunca Coordinación.
    public let permissionOptions: [StaffPermission] = [.checkin, .boxOffice, .totals]
    public private(set) var isSaving = false
    public private(set) var problem: String?

    public nonisolated var id: String { member.personId }

    private var nextId: Int
    private let coordination: [StaffGrant]
    private let calendar: TeamCalendar
    /// El día de cada función que se conoce: un permiso de un día alcanza sus funciones.
    private let sessionDays: [String: String]
    private let generation: Int
    private let repository: any TeamRepository
    private let session: any SessionStatus
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date
    private let onSaved: @MainActor (TeamMember) -> Void

    /// - Parameters:
    ///   - coordination: mis permisos de Coordinación vigentes en el evento: mi alcance y hasta cuándo.
    ///   - onSaved: cómo quedó la persona, cuando se guardó.
    public init(
        eventId: String,
        member: TeamMember,
        coordination: [StaffGrant],
        calendar: TeamCalendar,
        repository: any TeamRepository,
        session: any SessionStatus,
        isOnline: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date,
        onSaved: @escaping @MainActor (TeamMember) -> Void
    ) {
        self.eventId = eventId
        self.member = member
        self.coordination = coordination
        self.calendar = calendar
        self.repository = repository
        self.session = session
        self.isOnline = isOnline
        self.now = now
        self.onSaved = onSaved
        generation = session.generation
        sessionDays = calendar.sessionDays
        let editable = member.grants.filter { $0.editable && $0.permission != .coordination && $0.permission != .unknown }
        readOnly = member.grants.filter { !editable.contains($0) }
        let initial = editable.sorted(by: TeamViewModel.order).enumerated().map { index, grant in
            Draft(
                id: index,
                permission: grant.permission,
                scope: grant.sessionId.map(Scope.session) ?? grant.dayId.map(Scope.day) ?? .event,
                expires: grant.expiresAt != nil,
                expiresAt: grant.expiresAt ?? now(),
                error: nil
            )
        }
        drafts = initial
        nextId = initial.count
        var options = Self.options(coordination: coordination, calendar: calendar)
        // Un alcance de un permiso que ya tiene y que no se conoce por nombre (una función de más adelante) también se ofrece.
        for draft in initial where !options.contains(where: { $0.scope == draft.scope }) {
            options.append(ScopeOption(scope: draft.scope, title: calendar.name(sessionId: draft.scope.sessionId, dayId: draft.scope.dayId)))
        }
        scopeOptions = options
    }

    // MARK: - Lo que se muestra

    /// «Ana Torres».
    public var title: String { member.name.isEmpty ? "Sin nombre" : member.name }

    /// Lo más tarde que puede vencer un permiso con ese alcance (`nil`: no tiene límite), como la API: el vencimiento
    /// más tardío de mis permisos de Coordinación que lo alcanzan; si alguno no vence, no hay límite.
    public func latestExpiry(for scope: Scope) -> Date? {
        let covering = coordination.filter { Self.covers($0, scope, sessionDays: sessionDays) }
        guard !covering.isEmpty, !covering.contains(where: { $0.expiresAt == nil }) else { return nil }
        return covering.compactMap(\.expiresAt).max()
    }

    /// «Tiene que vencer a más tardar el sábado 12 de diciembre, 11:00 p.m. (cuando vence tu Coordinación)».
    public func expiryHint(for scope: Scope) -> String? {
        latestExpiry(for: scope).map { "Tiene que vencer a más tardar el \(StaffText.momentInSentence($0)) (cuando vence tu Coordinación)." }
    }

    // MARK: - Cambiar

    /// Agrega un permiso: Entrada, en el primer alcance que tengo; si mi Coordinación vence, con ese vencimiento.
    public func add() {
        guard !isSaving, let scope = scopeOptions.first?.scope else { return }
        let cap = latestExpiry(for: scope)
        drafts.append(Draft(id: nextId, permission: .checkin, scope: scope, expires: cap != nil, expiresAt: cap ?? now(), error: nil))
        nextId += 1
    }

    public func remove(_ id: Int) {
        guard !isSaving else { return }
        drafts.removeAll { $0.id == id }
    }

    /// Revisa el conjunto como la API y lo manda. Lo que no se acepta queda junto a su permiso.
    public func save() async {
        guard !isSaving, session.generation == generation, session.isSignedIn else { return }
        problem = nil
        guard validate() else { return }
        guard isOnline() else {
            problem = "Sin conexión. Los permisos se cambian con red."
            return
        }
        let permissions = drafts.map {
            PermissionInput(permission: $0.permission, dayId: $0.scope.dayId, sessionId: $0.scope.sessionId, expiresAt: $0.expires ? $0.expiresAt : nil)
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await repository.setPermissions(eventId: eventId, personId: member.personId, permissions: permissions)
            guard session.generation == generation else { return }
            onSaved(saved)
        } catch let rejected as StaffRejected {
            guard session.generation == generation else { return }
            var marked = false
            for (field, message) in rejected.fields {
                let parts = field.split(separator: ".")
                if parts.count == 4, parts[1] == "permissions", let index = Int(parts[2]), drafts.indices.contains(index) {
                    drafts[index].error = message
                    marked = true
                }
            }
            if !marked { problem = rejected.message }
        } catch {
            guard session.generation == generation else { return }
            problem = StaffText.failure(AppError(error), doing: "guardar los permisos")
        }
    }

    /// Las reglas de la API, antes de mandar. `false` si algo no se acepta (queda junto a su permiso).
    func validate() -> Bool {
        let date = now()
        var seen: Set<String> = []
        var valid = true
        for index in drafts.indices {
            var draft = drafts[index]
            draft.error = nil
            let key = "\(draft.permission.rawValue)|\(draft.scope)"
            let cap = latestExpiry(for: draft.scope)
            if draft.permission == .coordination || draft.permission == .unknown {
                draft.error = "Ese permiso no se da desde la app."
            } else if !coordination.contains(where: { Self.covers($0, draft.scope, sessionDays: sessionDays) }) {
                draft.error = "Está fuera de tu alcance en este evento."
            } else if seen.contains(key) {
                draft.error = "Ese permiso está repetido."
            } else if draft.expires, draft.expiresAt <= date {
                draft.error = "La fecha de vencimiento ya pasó: dale otra o quítalo."
            } else if let cap, !draft.expires || draft.expiresAt > cap {
                draft.error = "No puede vencer después que tu permiso de Coordinación (el \(StaffText.momentInSentence(cap)))."
            }
            seen.insert(key)
            if draft.error != nil { valid = false }
            drafts[index] = draft
        }
        return valid
    }

    // MARK: - Alcance

    /// Un permiso mío de Coordinación alcanza ese alcance (`StaffScopeSet.covers` en la API): uno de todo el evento,
    /// todo; uno de un día, ese día y sus funciones; uno de una función, esa función.
    static func covers(_ grant: StaffGrant, _ scope: Scope, sessionDays: [String: String] = [:]) -> Bool {
        if grant.isEventWide { return true }
        switch scope {
        case .event: return false
        case .day(let dayId): return grant.dayId == dayId
        case .session(let sessionId):
            return grant.sessionId == sessionId || (grant.dayId != nil && grant.dayId == sessionDays[sessionId])
        }
    }

    /// Los alcances que puedo dar: todo el evento (si coordino todo), y los días y funciones que se conocen dentro de
    /// mi alcance.
    static func options(coordination: [StaffGrant], calendar: TeamCalendar) -> [ScopeOption] {
        let sessionDays = calendar.sessionDays
        var options: [ScopeOption] = []
        if coordination.contains(where: \.isEventWide) { options.append(ScopeOption(scope: .event, title: "Todo el evento")) }
        for day in calendar.days where coordination.contains(where: { covers($0, .day(day.id)) }) {
            options.append(ScopeOption(scope: .day(day.id), title: "El \(StaffText.dayInSentence(day.date))"))
        }
        for session in calendar.sessions where !session.cancelled
            && coordination.contains(where: { covers($0, .session(session.id), sessionDays: sessionDays) }) {
            options.append(ScopeOption(scope: .session(session.id), title: StaffText.session(session)))
        }
        // Un alcance mío que no se conoce por nombre (una función de más adelante) también se ofrece.
        for grant in coordination where !grant.isEventWide {
            let scope: Scope = grant.sessionId.map(Scope.session) ?? grant.dayId.map(Scope.day) ?? .event
            if !options.contains(where: { $0.scope == scope }) {
                options.append(ScopeOption(scope: scope, title: calendar.name(sessionId: grant.sessionId, dayId: grant.dayId)))
            }
        }
        return options
    }
}
