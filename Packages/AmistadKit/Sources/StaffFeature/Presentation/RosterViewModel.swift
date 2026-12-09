import AmistadCore
import Foundation
import Observation

/// La lista de un evento y buscar en ella. Buscar es local e inmediato sobre lo guardado (nombre sin acentos ni
/// mayúsculas, a nombre de quién, y los últimos 4 dígitos del celular), con y sin red. Con red y sin resultados en
/// la lista, se ofrece buscar en el servidor (`staffSearch`). Cada resultado abre el registro, solo para ver.
///
/// **Solo con Taquilla** (sin Entrada) no hay lista guardada: se busca en el servidor, para cobrar. Esos resultados
/// llegan sin boletos, entradas ni credenciales; que no traigan boletos no quiere decir que no los tengan, y no se dice.
///
/// La huella de mi Entrada y las llaves se leen de mis permisos de ahora en cada uso: una lista bajada con otros
/// permisos no se muestra, y si la Entrada vence (también sin red) la lista deja de verse en ese momento. Se pone al
/// día cuando otra pantalla sincroniza (`reloadKey`), dice de cuándo es y si es vieja, y se sincroniza al jalar, al
/// volver al frente y cada cierto tiempo a la vista (`keepSynced`).
///
/// Con 5 000 registros, ordenar y normalizar los nombres (`RosterIndex`) se hace fuera del hilo principal y solo
/// cuando cambian los registros; cada búsqueda se recuerda mientras no cambie lo escrito ni la lista. Lo que llega
/// con otra sesión no se muestra.
@MainActor
@Observable
public final class RosterViewModel {
    /// Un registro, como se muestra en la lista.
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        /// A nombre de quién.
        public let name: String
        /// «5 personas», «3 personas · 1 ya no va».
        public let people: String
        /// «Pagado», «Falta pagar $250».
        public let payment: String
        public let needsAttention: Bool
        /// «Cancelado», «Venció el apartado»: solo lo que llega del servidor puede venir así.
        public let status: String?
    }

    /// La lista lista para mostrar: ordenada, con los nombres normalizados y las filas hechas.
    private struct Prepared: Sendable {
        let roster: StoredRoster
        let index: RosterIndex
        let all: [Row]
        let generation: Int
        let revision: Int
    }

    /// Lo que se escribe para buscar.
    public var query = "" {
        didSet {
            guard query != oldValue else { return }
            serverResults = nil
            serverProblem = nil
        }
    }
    public private(set) var isSearchingServer = false
    /// Lo que encontró el servidor, si se le preguntó por lo escrito ahora.
    public private(set) var serverResults: [RosterRegistration]?
    public private(set) var serverProblem: String?

    public let title: String
    private let eventId: String
    private let repository: any StaffRepository
    private let rosters: OfflineRosters
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private var prepared: Prepared?
    private var revisions = 0
    private var loadedStatus: OfflineRosters.Status?
    private var statusGeneration: Int?
    private var syncs = 0
    /// La sesión del refresco en camino: no se pide dos veces para la misma.
    private var refreshingGeneration: Int?
    /// La última búsqueda, mientras no cambie lo escrito ni la lista.
    @ObservationIgnored private var memo: (query: RosterQuery, revision: Int, found: [RosterRegistration], rows: [Row])?

    /// - Parameters:
    ///   - profile: mis permisos (de la entrada): de ahí salen la huella de mi Entrada y las llaves.
    ///   - sleep: cómo se espera entre sincronizaciones; las pruebas no esperan.
    public init(
        eventId: String,
        title: String,
        repository: any StaffRepository,
        rosters: OfflineRosters,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.eventId = eventId
        self.title = title
        self.repository = repository
        self.rosters = rosters
        self.session = session
        self.profile = profile
        self.now = now
        self.sleep = sleep
    }

    // MARK: - Permisos

    /// Tengo Entrada en el evento ahora.
    public var canCheckIn: Bool { profile()?.event(eventId)?.canCheckIn(at: now()) ?? false }

    /// Tengo Taquilla en el evento ahora: buscar en el servidor para cobrar, aunque no tenga Entrada.
    public var canSell: Bool { !(profile()?.event(eventId)?.grants(.boxOffice, at: now()).isEmpty ?? true) }

    /// La huella de mi Entrada ahora; `nil` sin Entrada.
    private var scope: String? {
        guard let event = profile()?.event(eventId), event.canCheckIn(at: now()) else { return nil }
        return event.checkinScope(at: now())
    }

    /// Cambia con la sesión, con mis permisos y cada vez que otra pantalla guarda o borra la lista: se vuelve a leer.
    public var reloadKey: String {
        "\(session.generation)|\(scope ?? "-")#\(rosters.version(of: eventId))"
    }

    // MARK: - Lo que se muestra

    /// La lista guardada, si es de esta sesión y de mis permisos de ahora.
    public var roster: StoredRoster? { current?.roster }

    private var current: Prepared? {
        guard let prepared, prepared.generation == session.generation, session.isSignedIn,
              let scope, prepared.roster.scope == scope else { return nil }
        return prepared
    }

    /// Cómo terminó la última sincronización (de esta sesión), mientras tenga Entrada.
    public var syncStatus: OfflineRosters.Status? {
        statusGeneration == session.generation && canCheckIn ? loadedStatus : nil
    }

    public var isSyncing: Bool { syncs > 0 }

    /// Se está refrescando la lista (de esta sesión).
    public var isRefreshing: Bool { refreshingGeneration == session.generation }

    /// «Lista de hace 12 min».
    public func rosterAge(at date: Date) -> String? {
        RosterText.age(roster, at: date)
    }

    /// Sin Entrada vigente, sin red, que falló, que no se guardó, que ya no hay permiso o que es vieja.
    public func rosterNotice(at date: Date) -> RosterNotice? {
        guard canCheckIn else {
            if canSell {
                return RosterNotice(
                    text: "Sin el permiso de Entrada no hay lista en el teléfono: busca en el servidor a quien vas a cobrarle. Los resultados no traen sus boletos ni entradas.",
                    isWarning: false
                )
            }
            return RosterNotice(text: "No tienes el permiso de Entrada vigente en este evento.", isWarning: true)
        }
        return RosterText.notice(
            roster: roster, status: syncStatus, isSyncing: isSyncing, downloading: rosters.downloading(eventId: eventId),
            renewing: rosters.needsRenewal(eventId: eventId), at: date
        )
    }

    /// Lo escrito todavía no se puede buscar (muy corto): por qué.
    public var queryProblem: String? {
        if case .failure(let problem)? = RosterQuery.parse(query) { return problem.message }
        return nil
    }

    /// Lo que coincide en la lista guardada; sin nada escrito, toda la lista, por nombre.
    public var localResults: [RosterRegistration] {
        guard let current else { return [] }
        switch RosterQuery.parse(query) {
        case nil: return current.index.all
        case .success(let parsed)?: return search(parsed, in: current).found
        case .failure?: return []
        }
    }

    public var rows: [Row] {
        guard let current else { return [] }
        switch RosterQuery.parse(query) {
        case nil: return current.all
        case .success(let parsed)?: return search(parsed, in: current).rows
        case .failure?: return []
        }
    }

    public var serverRows: [Row]? { serverResults?.map(Self.row) }

    /// Se ofrece buscar en el servidor: tengo Entrada (o Taquilla, para cobrar), lo escrito se puede buscar y en la
    /// lista no hay nada.
    public var canSearchServer: Bool {
        guard canCheckIn || canSell, case .success? = RosterQuery.parse(query), !isSearchingServer, serverResults == nil else { return false }
        return localResults.isEmpty
    }

    /// Un registro de la lista o de lo que encontró el servidor, para abrirlo.
    public func registration(_ id: String) -> RosterRegistration? {
        localResults.first { $0.id == id } ?? serverResults?.first { $0.id == id }
            ?? current?.roster.registrations.first { $0.id == id }
    }

    // MARK: - Cargar y sincronizar

    /// Al aparecer y cada vez que cambia `reloadKey`: la lista guardada.
    public func load() async {
        guard session.isSignedIn, let scope else { return }
        let generation = session.generation
        let saved = await rosters.saved(eventId: eventId, scope: scope)
        guard session.generation == generation else { return }
        await show(saved, generation: generation)
    }

    /// Jalar para refrescar, al volver al frente y cada cierto tiempo a la vista.
    public func refresh() async {
        let generation = session.generation
        guard session.isSignedIn, refreshingGeneration != generation, let scope else { return }
        refreshingGeneration = generation
        defer { if refreshingGeneration == generation { refreshingGeneration = nil } }
        syncs += 1
        defer { syncs -= 1 }
        let result = await rosters.sync(eventId: eventId, scope: scope, keys: profile()?.ticketKeys ?? [])
        guard session.generation == generation, result.status != .sessionChanged else { return }
        loadedStatus = result.status
        statusGeneration = generation
        if result.roster != nil || result.status == .noPermission {
            await show(result.roster, generation: generation)
        }
    }

    /// Mientras la pantalla está a la vista: sincroniza cada `interval`. Termina al cancelarse su tarea.
    public func keepSynced(every interval: Duration = .seconds(120)) async {
        while !Task.isCancelled {
            do {
                try await sleep(interval)
            } catch {
                return
            }
            await refresh()
        }
    }

    /// «Buscar en el servidor» con lo escrito.
    public func searchServer() async {
        guard canSearchServer, session.isSignedIn else { return }
        let generation = session.generation
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearchingServer = true
        serverProblem = nil
        defer { isSearchingServer = false }
        do {
            let found = try await repository.search(eventId: eventId, query: text)
            // De otra sesión, o de algo que ya se cambió: no se muestra.
            guard session.generation == generation, query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
            serverResults = found
        } catch {
            guard session.generation == generation, query.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
            if let rejected = error as? StaffRejected {
                serverProblem = rejected.message
                return
            }
            let appError = AppError(error)
            serverProblem = appError.reason == .offline
                ? "Sin conexión: solo se busca en la lista guardada."
                : StaffText.failure(appError, doing: "buscar en el servidor")
        }
    }

    /// Cuántas veces se preparó la lista (ordenar y normalizar): solo cambia cuando cambian los registros.
    var indexRevision: Int { prepared?.revision ?? 0 }

    // MARK: - Privado

    /// Muestra una lista. Si sus registros son los de la que ya se ve, no se vuelve a ordenar ni a normalizar; si no,
    /// se prepara fuera del hilo principal.
    private func show(_ roster: StoredRoster?, generation: Int) async {
        guard let roster else {
            prepared = nil
            return
        }
        if let prepared, prepared.generation == generation, prepared.roster.registrations == roster.registrations {
            self.prepared = Prepared(roster: roster, index: prepared.index, all: prepared.all, generation: generation, revision: prepared.revision)
            return
        }
        let registrations = roster.registrations
        let (index, all) = await Task.detached(priority: .userInitiated) {
            let index = RosterIndex(registrations)
            return (index, index.all.map(RosterViewModel.row))
        }.value
        guard session.generation == generation else { return }
        revisions += 1
        prepared = Prepared(roster: roster, index: index, all: all, generation: generation, revision: revisions)
    }

    private func search(_ query: RosterQuery, in current: Prepared) -> (found: [RosterRegistration], rows: [Row]) {
        if let memo, memo.query == query, memo.revision == current.revision {
            return (memo.found, memo.rows)
        }
        let found = current.index.search(query)
        let rows = found.map(Self.row)
        memo = (query, current.revision, found, rows)
        return (found, rows)
    }

    nonisolated static func row(_ registration: RosterRegistration) -> Row {
        let active = registration.attendees.filter(\.isActive).count
        let inactive = registration.attendees.count - active
        var people = StaffText.people(active)
        if inactive > 0 { people += inactive == 1 ? " · 1 ya no va" : " · \(inactive) ya no van" }
        return Row(
            id: registration.id,
            name: registration.contactName.isEmpty ? "Sin nombre" : registration.contactName,
            people: people,
            payment: registration.paymentState.text(amountDueCents: registration.amountDueCents),
            needsAttention: registration.paymentState.needsAttention,
            status: registration.status.notice
        )
    }
}
