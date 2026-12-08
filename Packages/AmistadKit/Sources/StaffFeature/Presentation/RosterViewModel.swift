import AmistadCore
import Foundation
import Observation

/// La lista de un evento y buscar en ella. Buscar es local e inmediato sobre lo guardado (nombre sin acentos ni
/// mayúsculas, a nombre de quién, y los últimos 4 dígitos del celular), con y sin red. Con red y sin resultados en
/// la lista, se ofrece buscar en el servidor (`staffSearch`). Cada resultado abre el registro, solo para ver.
///
/// Jalar para refrescar sincroniza la lista. Lo que llega con otra sesión no se muestra.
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

    /// Lo que se escribe para buscar.
    public var query = "" {
        didSet {
            guard query != oldValue else { return }
            serverResults = nil
            serverProblem = nil
        }
    }
    /// Se está refrescando la lista (de esta sesión).
    public var isRefreshing: Bool { refreshingGeneration == session.generation }
    public private(set) var isSearchingServer = false
    /// Lo que encontró el servidor, si se le preguntó por lo escrito ahora.
    public private(set) var serverResults: [RosterRegistration]?
    public private(set) var serverProblem: String?

    public let title: String
    private let eventId: String
    private let scope: String
    private let keys: [TicketKey]
    private let repository: any StaffRepository
    private let rosters: OfflineRosters
    private let session: any SessionStatus
    private var loaded: (roster: StoredRoster, index: RosterIndex, generation: Int)?
    /// La sesión del refresco en camino: no se pide dos veces para la misma.
    private var refreshingGeneration: Int?

    /// - Parameters:
    ///   - scope: la huella de mis permisos de Entrada, para sincronizar (`StaffEvent.checkinScope`).
    ///   - keys: las llaves que se guardan con la lista.
    public init(
        eventId: String,
        title: String,
        scope: String,
        keys: [TicketKey],
        repository: any StaffRepository,
        rosters: OfflineRosters,
        session: any SessionStatus
    ) {
        self.eventId = eventId
        self.title = title
        self.scope = scope
        self.keys = keys
        self.repository = repository
        self.rosters = rosters
        self.session = session
    }

    /// La lista guardada, si es de esta sesión.
    public var roster: StoredRoster? { current?.roster }

    private var current: (roster: StoredRoster, index: RosterIndex, generation: Int)? {
        guard let loaded, loaded.generation == session.generation, session.isSignedIn else { return nil }
        return loaded
    }

    /// Lo escrito todavía no se puede buscar (muy corto): por qué.
    public var queryProblem: String? {
        if case .failure(let problem)? = RosterQuery.parse(query) { return problem.message }
        return nil
    }

    /// Lo que coincide en la lista guardada; sin nada escrito, toda la lista, por nombre.
    public var localResults: [RosterRegistration] {
        guard let index = current?.index else { return [] }
        switch RosterQuery.parse(query) {
        case nil: return index.all
        case .success(let parsed)?: return index.search(parsed)
        case .failure?: return []
        }
    }

    public var rows: [Row] { localResults.map(Self.row) }

    public var serverRows: [Row]? { serverResults?.map(Self.row) }

    /// Se ofrece buscar en el servidor: lo escrito se puede buscar y en la lista no hay nada.
    public var canSearchServer: Bool {
        guard case .success? = RosterQuery.parse(query), !isSearchingServer, serverResults == nil else { return false }
        return localResults.isEmpty
    }

    /// Un registro de la lista o de lo que encontró el servidor, para abrirlo.
    public func registration(_ id: String) -> RosterRegistration? {
        localResults.first { $0.id == id } ?? serverResults?.first { $0.id == id }
            ?? current?.roster.registrations.first { $0.id == id }
    }

    /// Al aparecer: la lista guardada.
    public func load() async {
        guard session.isSignedIn else { return }
        let generation = session.generation
        let saved = await rosters.saved(eventId: eventId)
        guard session.generation == generation else { return }
        show(saved, generation: generation)
    }

    /// Jalar para refrescar.
    public func refresh() async {
        let generation = session.generation
        guard session.isSignedIn, refreshingGeneration != generation else { return }
        refreshingGeneration = generation
        defer { if refreshingGeneration == generation { refreshingGeneration = nil } }
        let result = await rosters.sync(eventId: eventId, scope: scope, keys: keys)
        guard session.generation == generation, result.status != .sessionChanged else { return }
        if result.roster != nil || result.status == .noPermission {
            show(result.roster, generation: generation)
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
            let appError = AppError(error)
            serverProblem = appError.reason == .offline
                ? "Sin conexión: solo se busca en la lista guardada."
                : StaffText.failure(appError, doing: "buscar en el servidor")
        }
    }

    private func show(_ roster: StoredRoster?, generation: Int) {
        if let roster {
            // La misma lista no se vuelve a ordenar ni a normalizar.
            if loaded?.roster != roster || loaded?.generation != generation {
                loaded = (roster, RosterIndex(roster.registrations), generation)
            }
        } else {
            loaded = nil
        }
    }

    static func row(_ registration: RosterRegistration) -> Row {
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
