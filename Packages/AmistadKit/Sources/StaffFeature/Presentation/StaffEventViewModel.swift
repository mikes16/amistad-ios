import AmistadCore
import Foundation
import Observation

/// La pantalla de un evento en Servidores, según mis permisos y mi alcance: qué permisos tengo (todo el evento, un
/// día o una función: se dice cuál, y si vence), cómo es la entrada y, con Entrada, la lista guardada en el teléfono.
///
/// En el paso 7a solo se ofrece lo que ya funciona: la lista y buscar (permiso Entrada). Escanear (7b) y taquilla,
/// totales y equipo (7c) entran aquí después; mientras, no hay botones que no hagan nada.
///
/// La lista se sincroniza al abrir, al volver al frente, al jalar para refrescar y cada cierto tiempo con la pantalla
/// a la vista (`keepSynced`). Sin red se usa lo guardado y se dice de cuándo es; si es vieja, se avisa. Lo que llega
/// con otra sesión no se muestra. Sin Entrada se ofrece pedirlo.
@MainActor
@Observable
public final class StaffEventViewModel {
    /// Lo que se sabe del evento por `staffAssignments` en sus días: cómo es la entrada y sus días y funciones.
    public struct Details: Equatable, Sendable {
        public var cancelled = false
        public var checkinMode: CheckinMode = .unknown
        public var ticketing: Ticketing = .unknown
        public var reentryAllowed = false
        public var credentials: [CredentialKind] = []
        public var points: [String] = []
        public var days: [StaffDay] = []
        public var sessions: [StaffSession] = []
    }

    /// Un permiso mío, como se muestra.
    public struct PermissionRow: Identifiable, Equatable, Sendable {
        public let id: String
        /// «Entrada».
        public let title: String
        /// «Todo el evento», «El sábado 12 de diciembre», «Función del sábado 12 de diciembre, 6:00 p.m.».
        public let scope: String
        /// «Vence el sábado 12 de diciembre, 11:00 p.m.».
        public let expiry: String?
    }

    /// Algo que decir sobre la lista.
    public struct Notice: Equatable, Sendable {
        public let text: String
        public let isWarning: Bool
    }

    public let eventId: String
    /// Lo que se sabe del evento por sus días, si es de esta sesión; `nil` mientras no llega (o si no se pudo).
    public var details: Details? {
        detailsGeneration == session.generation ? loadedDetails : nil
    }
    /// Se está sincronizando la lista (al abrir, al jalar o cada cierto tiempo: pueden coincidir).
    public var isSyncing: Bool { syncs > 0 }
    /// Cómo terminó la última sincronización (de esta sesión).
    public var syncStatus: OfflineRosters.Status? {
        loadedGeneration == session.generation ? loadedStatus : nil
    }
    /// La lista guardada, si es de esta sesión.
    public var roster: StoredRoster? {
        loadedGeneration == session.generation ? loadedRoster : nil
    }
    public private(set) var isRequesting = false
    /// Se pidió Entrada con esta pantalla abierta.
    public private(set) var requestedCheckin = false
    public private(set) var requestProblem: String?

    private var loadedDetails: Details?
    private var detailsGeneration: Int?
    private var syncs = 0
    private var loadedRoster: StoredRoster?
    private var loadedStatus: OfflineRosters.Status?
    private var loadedGeneration: Int?
    private let repository: any StaffRepository
    private let rosters: OfflineRosters
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    /// Una lista de más de una hora se avisa como vieja.
    public static let staleAfter: TimeInterval = 60 * 60

    /// - Parameters:
    ///   - profile: mis permisos (de la entrada).
    ///   - sleep: cómo se espera entre sincronizaciones; las pruebas no esperan.
    public init(
        eventId: String,
        repository: any StaffRepository,
        rosters: OfflineRosters,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.eventId = eventId
        self.repository = repository
        self.rosters = rosters
        self.session = session
        self.profile = profile
        self.now = now
        self.sleep = sleep
    }

    // MARK: - Lo que se muestra

    /// El evento, si tengo permisos en él.
    public var event: StaffEvent? { profile()?.event(eventId) }

    public var title: String { event?.title.localized ?? "Evento" }

    /// «Sábado 12 de diciembre».
    public var dates: String? { event.map { StaffText.dates($0.startsOn, $0.endsOn) } }

    /// No tengo ningún permiso vigente en el evento (me lo quitaron, o el enlace era de otro).
    public var hasNoPermissions: Bool { event.map { $0.permissions(at: now()).isEmpty } ?? true }

    public var isCancelled: Bool { details?.cancelled ?? false }

    /// Tengo Entrada: la lista y buscar.
    public var canCheckIn: Bool { event?.canCheckIn(at: now()) ?? false }

    public var permissionRows: [PermissionRow] {
        guard let event else { return [] }
        let date = now()
        return event.grants.filter { $0.isActive(at: date) && $0.permission != .unknown }
            .sorted { (StaffPermission.known.firstIndex(of: $0.permission) ?? 9, $0.id) < (StaffPermission.known.firstIndex(of: $1.permission) ?? 9, $1.id) }
            .map { grant in
                PermissionRow(
                    id: grant.id,
                    title: grant.permission.title,
                    scope: scope(of: grant),
                    expiry: grant.expiresAt.map { "Vence el \(StaffText.momentInSentence($0))" }
                )
            }
    }

    /// «Una entrada por función · Se permite reingreso».
    public var entryRules: String? {
        guard let details else { return nil }
        var parts: [String] = []
        switch details.checkinMode {
        case .singleUse: parts.append("Una sola entrada")
        case .perDay: parts.append("Una entrada por día")
        case .perSession: parts.append("Una entrada por función")
        case .unknown: break
        }
        if details.reentryAllowed { parts.append("Se permite reingreso") }
        if !details.credentials.isEmpty {
            parts.append("Se entrega: " + details.credentials.map { $0.title.lowercased() }.joined(separator: ", "))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// «240 registros · 612 personas».
    public var rosterSummary: String? {
        roster.map { "\(StaffText.registrations($0.registrations.count)) · \(StaffText.people($0.activePeople))" }
    }

    /// «Lista de hace 12 min».
    public func rosterAge(at date: Date) -> String? {
        roster.map { "Lista de \(StaffText.age(of: $0.syncedAt, now: date))" }
    }

    /// Lo que hay que decir de la lista: que se está bajando, sin red, que falló, que ya no hay permiso o que es vieja.
    public func rosterNotice(at date: Date) -> Notice? {
        if isSyncing, roster == nil {
            let count = rosters.downloading(eventId: eventId) ?? 0
            let text = count > 0 ? "Descargando la lista… \(StaffText.registrations(count))." : "Descargando la lista…"
            return Notice(text: text, isWarning: false)
        }
        let isStale = roster.map { date.timeIntervalSince($0.syncedAt) > Self.staleAfter } ?? false
        let stale = "La lista tiene más de una hora: puede faltar quien se registró o pagó después."
        switch syncStatus {
        case .noPermission:
            return Notice(text: "Ya no tienes el permiso de Entrada en este evento. La lista guardada se borró.", isWarning: true)
        case .offline:
            guard roster != nil else {
                return Notice(text: "Sin conexión y sin lista guardada. Conéctate para descargarla.", isWarning: true)
            }
            return Notice(text: isStale ? "Sin conexión. \(stale)" : "Sin conexión: usas la lista guardada.", isWarning: true)
        case .failed(let error):
            let what = StaffText.failure(error, doing: "actualizar la lista")
            guard roster != nil else { return Notice(text: what, isWarning: true) }
            return Notice(text: isStale ? "\(what) \(stale)" : "\(what) Usas la lista guardada.", isWarning: true)
        case .synced, .sessionChanged, nil:
            return isStale ? Notice(text: stale, isWarning: true) : nil
        }
    }

    /// Hay una solicitud pendiente de Entrada en este evento (de antes, o pedida aquí).
    public var hasPendingCheckinRequest: Bool {
        requestedCheckin || (profile()?.accessRequests.contains {
            $0.status == .pending && $0.eventId == eventId && ($0.permission == .checkin || $0.permission == nil)
        } ?? false)
    }

    // MARK: - Cargar

    /// Cómo es la entrada, y los días y funciones del evento: `staffAssignments` en cada día del evento (hasta 14).
    /// Si no llega, los permisos se describen sin nombres de días ni funciones.
    public func loadDetails() async {
        guard let event, session.isSignedIn else { return }
        let generation = session.generation
        var merged = Details()
        var found = false
        for day in Self.days(from: event.startsOn, to: event.endsOn).prefix(14) {
            guard let assignments = try? await repository.assignments(on: day) else { return }
            guard session.generation == generation else { return }
            guard let assignment = assignments.first(where: { $0.id == eventId }) else { continue }
            found = true
            merged.cancelled = merged.cancelled || assignment.cancelled
            merged.checkinMode = assignment.checkinMode
            merged.ticketing = assignment.ticketing
            merged.reentryAllowed = assignment.reentryAllowed
            merged.credentials = assignment.credentials
            merged.points = assignment.points
            merged.days += assignment.days.filter { day in !merged.days.contains { $0.id == day.id } }
            merged.sessions += assignment.sessions.filter { session in !merged.sessions.contains { $0.id == session.id } }
        }
        if found {
            loadedDetails = merged
            detailsGeneration = generation
        }
    }

    /// Al abrir: lo guardado de inmediato, y luego se sincroniza.
    public func open() async {
        guard session.isSignedIn else { return }
        let generation = session.generation
        if loadedGeneration != generation {
            loadedRoster = nil
            loadedStatus = nil
            loadedGeneration = generation
        }
        if canCheckIn, loadedRoster == nil {
            let saved = await rosters.saved(eventId: eventId)
            guard session.generation == generation else { return }
            if loadedRoster == nil { loadedRoster = saved }
        }
        await sync()
    }

    /// Sincroniza la lista: al abrir, al volver al frente y al jalar para refrescar. Sin Entrada no hay lista.
    public func sync() async {
        guard let event, session.isSignedIn, let profile = profile() else { return }
        let generation = session.generation
        guard event.canCheckIn(at: now()) else { return }
        syncs += 1
        defer { syncs -= 1 }
        let result = await rosters.sync(eventId: eventId, scope: event.checkinScope(at: now()), keys: profile.ticketKeys)
        guard session.generation == generation, result.status != .sessionChanged else { return }
        loadedGeneration = generation
        loadedRoster = result.roster
        loadedStatus = result.status
    }

    /// Mientras la pantalla está a la vista: sincroniza cada `interval`. Termina al cancelarse su tarea.
    public func keepSynced(every interval: Duration = .seconds(120)) async {
        while !Task.isCancelled {
            do {
                try await sleep(interval)
            } catch {
                return
            }
            await sync()
        }
    }

    /// «Pedir permiso de Entrada» en este evento. Si ya había una pendiente, la API regresa esa.
    public func requestCheckin() async {
        guard !isRequesting, !hasPendingCheckinRequest, session.isSignedIn else { return }
        let generation = session.generation
        isRequesting = true
        requestProblem = nil
        defer { isRequesting = false }
        do {
            _ = try await repository.requestAccess(eventId: eventId, permission: .checkin)
            guard session.generation == generation else { return }
            requestedCheckin = true
        } catch {
            guard session.generation == generation else { return }
            requestProblem = StaffText.failure(AppError(error), doing: "enviar tu solicitud")
        }
    }

    // MARK: - Privado

    /// Qué alcanza un permiso, con los nombres de días y funciones si se saben.
    private func scope(of grant: StaffGrant) -> String {
        if let sessionId = grant.sessionId {
            return details?.sessions.first { $0.id == sessionId }.map(StaffText.session) ?? "Una función del evento"
        }
        if let dayId = grant.dayId {
            return details?.days.first { $0.id == dayId }.map { "El \(StaffText.dayInSentence($0.date))" } ?? "Un día del evento"
        }
        return "Todo el evento"
    }

    /// Los días del calendario de `start` a `end` (los dos incluidos).
    static func days(from start: CalendarDay, to end: CalendarDay) -> [CalendarDay] {
        guard var date = start.date, let last = end.date, start <= end else { return [start] }
        var days: [CalendarDay] = []
        while date <= last.addingTimeInterval(1), days.count < 60 {
            days.append(CalendarDay(date))
            guard let next = ChurchTime.calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return days
    }
}
