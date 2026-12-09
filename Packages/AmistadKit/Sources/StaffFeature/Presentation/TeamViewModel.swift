import AmistadCore
import Foundation
import Observation

/// El equipo de un evento (permiso Coordinación): quién sirve, con qué permisos, de qué alcance y hasta cuándo, y
/// cambiar los de una persona como conjunto (`TeamMemberEditor`).
///
/// Yo aparezco sin poder editarme. Coordinación se ve pero no se da ni se quita (la da la iglesia desde el panel). Lo
/// que está fuera de mi alcance se ve y no se cambia. A alguien que todavía no está en el equipo se le suma por su
/// **solicitud de acceso** (`staffAccessRequests`, la más vieja primero): aprobarla con los permisos que elijo (el mismo
/// editor) o rechazarla. Sin llave de idempotencia: si al decidir ya no estaba pendiente, se dice y se vuelven a leer el
/// equipo y las solicitudes; después de aprobar, también (aprobar puede cerrar otras de la misma persona).
///
/// Solo con red. Sin el permiso (se quitó o venció a medio uso) la pantalla se cierra con el aviso; lo que llega con
/// otra sesión no se muestra.
@MainActor
@Observable
public final class TeamViewModel {
    /// Alguien del equipo, como se muestra.
    public struct MemberRow: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let isMe: Bool
        public let grants: [GrantLine]
        /// Puedo cambiar sus permisos (dentro de mi alcance): todos menos yo.
        public let canEdit: Bool
    }

    /// Un permiso, como se muestra: «Entrada · Todo el evento · Vence el sábado 12 de diciembre, 11:00 p.m.».
    public struct GrantLine: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let scope: String
        public let expiry: String?
        public let expired: Bool
        /// Por qué no se puede cambiar: Coordinación, o fuera de mi alcance.
        public let note: String?
    }

    public let eventId: String
    public private(set) var isLoading = false
    public private(set) var problem: String?
    /// Los días y funciones que se conocen (de ayer a hoy + 12), para nombrar y elegir alcances.
    public private(set) var calendar = TeamCalendar()
    /// Los permisos de una persona que se están cambiando (o los de una solicitud que se aprueba).
    public var editing: TeamMemberEditor?
    /// Las solicitudes de acceso pendientes, la más vieja primero.
    public private(set) var requests: [TeamAccessRequest] = []
    /// Se está rechazando esta solicitud.
    public private(set) var rejecting: String?
    /// Lo que se dice de las solicitudes (una que ya no estaba pendiente, un error).
    public private(set) var requestsNotice: String?

    private var members: [TeamMember] = []
    private var loadedGeneration: Int?
    private let repository: any StaffRepository & TeamRepository
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date

    public init(
        eventId: String,
        repository: any StaffRepository & TeamRepository,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        isOnline: @escaping @MainActor () -> Bool = { true },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.eventId = eventId
        self.repository = repository
        self.session = session
        self.profile = profile
        self.isOnline = isOnline
        self.now = now
    }

    // MARK: - Lo que se muestra

    private var event: StaffEvent? { profile()?.event(eventId) }

    public var title: String { event?.title.localized ?? "Equipo" }

    /// Mis permisos de Coordinación vigentes.
    var coordination: [StaffGrant] { event?.grants(.coordination, at: now()) ?? [] }

    public var hasPermission: Bool { session.isSignedIn && !coordination.isEmpty }

    public var closedNotice: String? {
        hasPermission ? nil : "Ya no tienes el permiso de Coordinación en este evento."
    }

    /// «Coordinas todo el evento», «Coordinas: Función del sábado…».
    public var scope: String {
        let grants = coordination
        if grants.contains(where: \.isEventWide) { return "Coordinas todo el evento." }
        let names = grants.map { calendar.name(sessionId: $0.sessionId, dayId: $0.dayId) }
        return "Coordinas: " + Array(Set(names)).sorted().joined(separator: " · ") + "."
    }

    /// El equipo, si es de esta sesión y todavía coordino; yo primero.
    public var rows: [MemberRow] {
        guard hasPermission, loadedGeneration == session.generation else { return [] }
        let date = now()
        return members.sorted { ($0.isMe ? 0 : 1, $0.name) < ($1.isMe ? 0 : 1, $1.name) }.map { member in
            MemberRow(
                id: member.personId,
                name: member.name.isEmpty ? "Sin nombre" : member.name,
                isMe: member.isMe,
                grants: member.grants.sorted(by: Self.order).map { line($0, isMe: member.isMe, at: date) },
                canEdit: !member.isMe
            )
        }
    }

    private func line(_ grant: TeamGrant, isMe: Bool, at date: Date) -> GrantLine {
        let note: String? = if grant.permission == .coordination {
            "La da la iglesia desde el panel."
        } else if !grant.editable, !isMe {
            "Fuera de tu alcance."
        } else {
            nil
        }
        let expired = grant.expired || (grant.expiresAt.map { $0 <= date } ?? false)
        return GrantLine(
            id: grant.id,
            title: grant.permission.title,
            scope: calendar.name(sessionId: grant.sessionId, dayId: grant.dayId),
            expiry: grant.expiresAt.map { expired ? "Venció el \(StaffText.momentInSentence($0))" : "Vence el \(StaffText.momentInSentence($0))" },
            expired: expired,
            note: note
        )
    }

    static func order(_ lhs: TeamGrant, _ rhs: TeamGrant) -> Bool {
        let index = { (grant: TeamGrant) in StaffPermission.known.firstIndex(of: grant.permission) ?? 9 }
        return (index(lhs), lhs.id) < (index(rhs), rhs.id)
    }

    // MARK: - Cargar

    /// Al abrir: los días y funciones que se conocen, el equipo y las solicitudes.
    public func open() async {
        await loadCalendar()
        await load()
    }

    /// Una solicitud pendiente, como se muestra.
    public struct RequestRow: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        /// «Pide Entrada · 9 de diciembre, 10:30 a.m.».
        public let detail: String
        /// Quien pidió ya no tiene cuenta: solo se puede rechazar.
        public let note: String?
        public let canApprove: Bool
    }

    public var requestRows: [RequestRow] {
        guard hasPermission, loadedGeneration == session.generation else { return [] }
        return requests.map { request in
            RequestRow(
                id: request.id,
                name: request.name.isEmpty ? "Sin nombre" : request.name,
                detail: "\(TeamText.asked(request.permission)) · \(StaffText.momentInSentence(request.createdAt))",
                note: request.hasAccount ? nil : TeamText.noAccount,
                canApprove: request.hasAccount
            )
        }
    }

    /// Las solicitudes pendientes (al abrir, al jalar y después de decidir una).
    public func loadRequests() async {
        guard hasPermission else { return }
        let generation = session.generation
        do {
            let pending = try await repository.accessRequests(eventId: eventId)
            guard session.generation == generation else { return }
            requests = pending
        } catch {
            guard session.generation == generation, !isCancellation(error) else { return }
            requestsNotice = StaffText.failure(AppError(error), doing: "traer las solicitudes")
        }
    }

    /// «Aprobar»: abre el editor con lo que pidió, para elegir qué se le da.
    public func approve(_ requestId: String) {
        guard hasPermission, let request = requests.first(where: { $0.id == requestId }), request.hasAccount else { return }
        let generation = session.generation
        requestsNotice = nil
        editing = TeamMemberEditor(
            eventId: eventId,
            member: TeamMember(personId: request.personId, name: request.name, isMe: false, grants: []),
            coordination: coordination,
            calendar: calendar,
            repository: repository,
            session: session,
            isOnline: isOnline,
            now: now,
            approving: request,
            onStale: { [weak self] notice in
                guard let self, self.session.generation == generation else { return }
                self.editing = nil
                self.requestsNotice = notice
                Task { await self.reloadAll() }
            }
        ) { [weak self] _ in
            guard let self, self.session.generation == generation else { return }
            self.editing = nil
            Task { await self.reloadAll() }
        }
    }

    /// «Rechazar», ya confirmado.
    public func reject(_ requestId: String) async {
        guard hasPermission, rejecting == nil, requests.contains(where: { $0.id == requestId }) else { return }
        guard isOnline() else {
            requestsNotice = "Sin conexión. Las solicitudes se deciden con red."
            return
        }
        let generation = session.generation
        rejecting = requestId
        requestsNotice = nil
        defer { rejecting = nil }
        do {
            let decision = try await repository.reject(requestId: requestId)
            guard session.generation == generation else { return }
            switch decision {
            case .rejected:
                requests.removeAll { $0.id == requestId }
            case .approved:
                requestsNotice = TeamText.notPending(.approved)
                await reloadAll()
            case .notPending(let status, _):
                requestsNotice = TeamText.notPending(status)
                await reloadAll()
            }
        } catch {
            guard session.generation == generation else { return }
            let appError = AppError(error)
            if let stale = TeamText.decisionFailure(appError) {
                requestsNotice = stale
                await reloadAll()
            } else {
                requestsNotice = StaffText.failure(appError, doing: "rechazar la solicitud")
            }
        }
    }

    /// El equipo y las solicitudes, otra vez (después de decidir una).
    private func reloadAll() async {
        await load()
    }

    /// El equipo (al abrir y al jalar).
    public func load() async {
        guard hasPermission, !isLoading else { return }
        let generation = session.generation
        isLoading = true
        defer { isLoading = false }
        do {
            let team = try await repository.team(eventId: eventId)
            guard session.generation == generation else { return }
            members = team
            loadedGeneration = generation
            problem = nil
            await loadRequests()
        } catch {
            // De otra sesión, o cancelada (no es un error).
            guard session.generation == generation, !isCancellation(error) else { return }
            let appError = AppError(error)
            problem = appError.reason == .offline
                ? "Sin conexión. El equipo se ve y se cambia con red."
                : StaffText.failure(appError, doing: "traer el equipo")
        }
    }

    /// Los días y funciones del evento dentro de mi alcance (`staffEvent`, en una consulta), para nombrarlos y
    /// elegirlos. Si no llega, se nombran «Un día del evento».
    func loadCalendar() async {
        guard event != nil, session.isSignedIn else { return }
        let generation = session.generation
        guard let assignment = try? await repository.event(id: eventId), session.generation == generation else { return }
        calendar = TeamCalendar(days: assignment.days, sessions: assignment.sessions)
    }

    // MARK: - Cambiar

    /// Abre los permisos de una persona para cambiarlos (no yo).
    public func edit(_ personId: String) {
        guard hasPermission, let member = members.first(where: { $0.personId == personId }), !member.isMe else { return }
        let generation = session.generation
        editing = TeamMemberEditor(
            eventId: eventId,
            member: member,
            coordination: coordination,
            calendar: calendar,
            repository: repository,
            session: session,
            isOnline: isOnline,
            now: now
        ) { [weak self] saved in
            guard let self, self.session.generation == generation else { return }
            self.members = self.members.map { $0.personId == saved.personId ? saved : $0 }
            self.editing = nil
        }
    }
}

/// Los días y funciones que se conocen de un evento, para nombrarlos.
public struct TeamCalendar: Equatable, Sendable {
    public var days: [StaffDay] = []
    public var sessions: [StaffSession] = []

    public init(days: [StaffDay] = [], sessions: [StaffSession] = []) {
        self.days = days
        self.sessions = sessions
    }

    /// El día de cada función que lo tiene.
    var sessionDays: [String: String] {
        Dictionary(sessions.compactMap { session in session.dayId.map { (session.id, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    /// «Todo el evento», «El sábado 12 de diciembre», «Función del sábado 12 de diciembre, 6:00 p.m.».
    public func name(sessionId: String?, dayId: String?) -> String {
        if let sessionId {
            return sessions.first { $0.id == sessionId }.map(StaffText.session) ?? "Una función del evento"
        }
        if let dayId {
            return days.first { $0.id == dayId }.map { "El \(StaffText.dayInSentence($0.date))" } ?? "Un día del evento"
        }
        return "Todo el evento"
    }
}
