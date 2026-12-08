import AmistadCore
import Foundation
import Observation

/// La pantalla de un evento en Servidores, según mis permisos y mi alcance: qué permisos tengo (todo el evento, un
/// día o una función: se dice cuál, y si vence), cómo es la entrada y, con Entrada, la lista guardada en el teléfono.
///
/// Cada sección aparece solo con su permiso y dice su alcance: con Entrada, escanear, la lista y buscar; con Taquilla,
/// vender en puerta; con Totales, cómo va el evento; con Coordinación, el equipo. Si un permiso se quita o vence, su
/// sección deja de mostrarse en ese momento (también sin red, con el reloj del teléfono).
///
/// La lista se sincroniza al abrir, al volver al frente, al jalar para refrescar y cada cierto tiempo con la pantalla
/// a la vista (`keepSynced`). Sin red se usa lo guardado y se dice de cuándo es; si es vieja, se avisa. Lo que llega
/// con otra sesión no se muestra. Sin Entrada se ofrece pedirlo, salvo si el evento ya terminó.
///
/// Si mi cuenta tiene un cobro en puerta sin confirmar en el evento (`PendingCharges`), la pantalla lo muestra y deja
/// revisarlo o descartarlo, tenga o no Taquilla: es la entrada a él aunque se haya quitado el permiso.
///
/// La pantalla vuelve a cargar (días, funciones y lista) cada vez que cambian mis permisos en el evento
/// (`permissionKey`): la notificación «te dieron Entrada» puede abrirla antes de que lleguen. Y vuelve a leer la lista
/// cuando otra pantalla la actualizó (`rosterKey`). Una Entrada que vence (también sin red, con el reloj del
/// teléfono) deja de mostrar la lista en ese momento.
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

    public let eventId: String
    /// Lo que se sabe del evento por sus días, si es de esta sesión; `nil` mientras no llega (o si no se pudo).
    public var details: Details? {
        detailsGeneration == session.generation ? loadedDetails : nil
    }
    /// Se está sincronizando la lista (al abrir, al jalar o cada cierto tiempo: pueden coincidir).
    public var isSyncing: Bool { syncs > 0 }
    /// Cómo terminó la última sincronización (de esta sesión), mientras tenga Entrada.
    public var syncStatus: OfflineRosters.Status? {
        loadedGeneration == session.generation && canCheckIn ? loadedStatus : nil
    }
    /// La lista guardada, si es de esta sesión y todavía tengo Entrada.
    public var roster: StoredRoster? {
        loadedGeneration == session.generation && canCheckIn ? loadedRoster : nil
    }
    public private(set) var isRequesting = false
    /// Se pidió Entrada con esta pantalla abierta.
    public private(set) var requestedCheckin = false
    public private(set) var requestProblem: String?
    /// «Revisar» el cobro sin confirmar tampoco tuvo respuesta.
    public private(set) var pendingProblem: String?
    /// Se resolvió el cobro sin confirmar: cómo terminó.
    public private(set) var pendingNotice: String?
    /// Era una venta y se vendió: lo vendido, con sus boletos (hasta cerrarlo).
    public private(set) var resolvedSale: BoxOfficeSale?
    private var isReviewing = false

    private var loadedDetails: Details?
    private var detailsGeneration: Int?
    private var syncs = 0
    private var loadedRoster: StoredRoster?
    private var loadedStatus: OfflineRosters.Status?
    private var loadedGeneration: Int?
    private let repository: any StaffRepository
    private let rosters: OfflineRosters
    private let charges: PendingCharges?
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    /// Una lista de más de una hora se avisa como vieja.
    public static let staleAfter = RosterText.staleAfter

    /// - Parameters:
    ///   - charges: los cobros sin confirmar (los de taquilla).
    ///   - profile: mis permisos (de la entrada).
    ///   - sleep: cómo se espera entre sincronizaciones; las pruebas no esperan.
    public init(
        eventId: String,
        repository: any StaffRepository,
        rosters: OfflineRosters,
        charges: PendingCharges? = nil,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.eventId = eventId
        self.repository = repository
        self.rosters = rosters
        self.charges = charges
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

    /// No tengo ningún permiso vigente en el evento (me lo quitaron, venció, o el enlace era de otro).
    public var hasNoPermissions: Bool { event.map { $0.permissions(at: now()).isEmpty } ?? true }

    public var isCancelled: Bool { details?.cancelled ?? false }

    /// El evento ya terminó (en la fecha de la iglesia): no se ofrece pedir permisos.
    public var hasEnded: Bool { event.map { $0.endsOn < CalendarDay(now()) } ?? false }

    /// Tengo Entrada: la lista y buscar.
    public var canCheckIn: Bool { event?.canCheckIn(at: now()) ?? false }

    /// Tengo Taquilla: vender en puerta.
    public var canSell: Bool { !(event?.grants(.boxOffice, at: now()).isEmpty ?? true) }

    /// Tengo Totales: cómo va el evento.
    public var canSeeTotals: Bool { !(event?.grants(.totals, at: now()).isEmpty ?? true) }

    /// Tengo Coordinación: el equipo.
    public var canCoordinate: Bool { !(event?.grants(.coordination, at: now()).isEmpty ?? true) }

    /// Lo que alcanza un permiso mío vigente: «Todo el evento», o sus días y funciones. `nil` sin ese permiso.
    public func scope(of permission: StaffPermission) -> String? {
        let grants = event?.grants(permission, at: now()) ?? []
        guard !grants.isEmpty else { return nil }
        if grants.contains(where: \.isEventWide) { return "Todo el evento" }
        return Array(Set(grants.map(scope(of:)))).sorted().joined(separator: " · ")
    }

    /// Se ofrece «Pedir permiso de Entrada»: sin Entrada, sin una pendiente y con el evento por venir.
    public var canRequestCheckin: Bool {
        !canCheckIn && !hasPendingCheckinRequest && !hasEnded && session.isSignedIn
    }

    /// La huella de mis permisos vigentes en el evento (y de la sesión): la pantalla vuelve a cargar cuando cambia.
    public var permissionKey: String {
        let date = now()
        let grants = (event?.grants ?? []).filter { $0.isActive(at: date) }.map { grant in
            "\(grant.permission.rawValue):\(grant.dayId ?? ""):\(grant.sessionId ?? "")"
        }
        return "\(session.generation)|" + grants.sorted().joined(separator: ",")
    }

    /// Cambia cuando otra pantalla guardó o borró la lista: se vuelve a leer.
    public var rosterKey: String {
        "\(permissionKey)#\(rosters.version(of: eventId))"
    }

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
        RosterText.age(roster, at: date)
    }

    /// Lo que hay que decir de la lista: que se está bajando, sin red, que falló, que no se guardó, que ya no hay
    /// permiso o que es vieja.
    public func rosterNotice(at date: Date) -> RosterNotice? {
        guard canCheckIn else { return nil }
        return RosterText.notice(
            roster: roster, status: syncStatus, isSyncing: isSyncing, downloading: rosters.downloading(eventId: eventId), at: date
        )
    }

    /// Hay una solicitud pendiente de Entrada en este evento (de antes, o pedida aquí).
    public var hasPendingCheckinRequest: Bool {
        requestedCheckin || (profile()?.accessRequests.contains {
            $0.status == .pending && $0.eventId == eventId && ($0.permission == .checkin || $0.permission == nil)
        } ?? false)
    }

    // MARK: - Cargar

    /// Cómo es la entrada, y los días y funciones del evento: `staffAssignments` de ayer a hoy + 12 (la fecha de la
    /// iglesia), dentro del evento, como el escáner (`DoorRules.window`). Si no llega, los permisos se describen sin
    /// nombres de días ni funciones (tampoco los de fuera de esos 14 días).
    public func loadDetails() async {
        guard let event, session.isSignedIn else { return }
        let generation = session.generation
        var merged = Details()
        var found = false
        for day in DoorRules.window(startsOn: event.startsOn, endsOn: event.endsOn, today: CalendarDay(now())) {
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

    /// Al abrir y cada vez que cambian mis permisos: lo guardado de inmediato, y luego se sincroniza.
    public func open() async {
        await reload()
        await sync()
    }

    /// Vuelve a leer la lista guardada (otra pantalla la actualizó o la borró).
    public func reload() async {
        guard session.isSignedIn else { return }
        let generation = session.generation
        if loadedGeneration != generation {
            loadedRoster = nil
            loadedStatus = nil
            loadedGeneration = generation
        }
        guard let event, event.canCheckIn(at: now()) else { return }
        let saved = await rosters.saved(eventId: eventId, scope: event.checkinScope(at: now()))
        guard session.generation == generation else { return }
        loadedRoster = saved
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
        guard !isRequesting, canRequestCheckin else { return }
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
            requestProblem = (error as? StaffRejected)?.message ?? StaffText.failure(AppError(error), doing: "enviar tu solicitud")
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
}

// MARK: - El cobro sin confirmar

public extension StaffEventViewModel {
    /// El cobro en puerta sin confirmar de mi cuenta en el evento, si hay.
    var pending: PendingCharges.State? { charges?.state(eventId: eventId) }

    /// Se está mandando (o revisando) un cobro del evento.
    var isCharging: Bool { isReviewing || (charges?.isSending(eventId: eventId) ?? false) }

    /// Lee el cobro sin confirmar del evento (al abrir; también lo que no se pudo leer antes).
    func loadPending() async {
        await charges?.load(eventId: eventId)
    }

    /// «Revisar»: con la misma llave y lo mismo que se mandó. Se dice cómo terminó; una venta muestra lo vendido.
    func reviewPending() async {
        guard let charges, !isCharging, case .unconfirmed = pending else { return }
        let generation = session.generation
        isReviewing = true
        defer { isReviewing = false }
        pendingProblem = nil
        pendingNotice = nil
        let outcome = await charges.review(eventId: eventId)
        guard session.generation == generation else { return }
        switch outcome {
        case .unknown:
            if case .unconfirmed(let still) = pending { pendingProblem = BoxOfficeText.noAnswerAgain(still.lastSentAt) }
        case .sold(let sale):
            resolvedSale = sale
            pendingNotice = BoxOfficeText.resolved(outcome)
        default:
            pendingNotice = BoxOfficeText.resolved(outcome)
        }
    }

    /// «Descartar», ya confirmado: uno que no se puede confirmar, después de revisarlo en el panel.
    func discardPending() async {
        guard let charges, !isCharging, case .cannotConfirm = pending else { return }
        await charges.discard(eventId: eventId)
    }

    /// Cerrar lo vendido que se resolvió aquí.
    func closeResolvedSale() {
        resolvedSale = nil
    }
}
