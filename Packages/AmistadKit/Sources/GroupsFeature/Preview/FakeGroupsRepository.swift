import AmistadCore
import Foundation

/// El directorio sin red, para vistas previas y pruebas: filtra por tipo y zona como la API (la zona sin distinguir
/// mayúsculas) y contesta «Quiero unirme» con el mensaje de la API.
public actor FakeGroupsRepository: GroupsRepository {
    private let all: [GroupSummary]
    private let descriptions: [GroupSummary.ID: LocalizedText]
    private let pageSize: Int
    private var error: (any Error & Sendable)?

    /// Lo que se pidió del directorio, en orden.
    public private(set) var requests: [(cursor: String?, filter: GroupFilter)] = []
    /// Los cursores que se pidieron, en orden.
    public var requestedCursors: [String?] { requests.map(\.cursor) }
    /// Los grupos que se pidieron completos, en orden.
    public private(set) var groupRequests: [GroupSummary.ID] = []
    /// Las solicitudes para unirse, en orden.
    public private(set) var joinRequests: [(groupId: String, name: String?, phone: String?)] = []

    static let received = "Recibimos tu solicitud. Quien dirige el grupo se pondrá en contacto contigo."

    /// - Parameter failing: si es `true`, todo falla sin conexión.
    public init(
        groups: [GroupSummary] = GroupSummary.samples,
        descriptions: [GroupSummary.ID: LocalizedText] = ["g_1": LocalizedText(es: "Matrimonios que se reúnen en casa a platicar y orar.")],
        pageSize: Int = 50,
        failing: Bool = false
    ) {
        all = groups
        self.descriptions = descriptions
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: (any Error & Sendable)?) {
        self.error = error
    }

    public func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary> {
        requests.append((cursor, filter))
        if let error { throw error }
        let found = all.filter { group in
            (filter.type.map { group.type == $0 } ?? true)
                && (filter.zone.map { group.zone?.lowercased() == $0.lowercased() } ?? true)
        }
        return Page(slicing: found, first: pageSize, after: cursor)
    }

    public func group(id: GroupSummary.ID) async throws -> GroupDetail {
        groupRequests.append(id)
        if let error { throw error }
        guard let group = all.first(where: { $0.id == id }) else { throw AppError(.failed, code: "not_found") }
        return GroupDetail(group: group, description: descriptions[id])
    }

    public func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String {
        joinRequests.append((groupId, name, phone))
        if let error { throw error }
        guard all.contains(where: { $0.id == groupId }) else { throw AppError(.failed, code: "not_found") }
        return Self.received
    }
}

/// Mi perfil fijo, para vistas previas y pruebas.
public actor FixedJoinProfile: JoinProfileRepository {
    private var me: Me
    private var error: AppError?
    public private(set) var requests = 0

    public init(_ me: Me = .sample) {
        self.me = me
    }

    public func setFailure(_ error: AppError?) {
        self.error = error
    }

    /// Mi perfil cambió (lo corregí en «Mi cuenta»).
    public func set(_ me: Me) {
        self.me = me
    }

    public func me() async throws -> Me {
        requests += 1
        if let error { throw error }
        return me
    }
}

public extension GroupsViewModel {
    static func preview(_ scenario: PreviewScenario = .samples) -> GroupsViewModel {
        let repository = FakeGroupsRepository(
            groups: scenario == .empty ? [] : GroupSummary.samples,
            failing: scenario == .offline
        )
        return GroupsViewModel(repository: repository)
    }
}

public extension GroupDetailViewModel {
    static func preview(_ scenario: PreviewScenario = .samples) -> GroupDetailViewModel {
        GroupDetailViewModel(
            group: GroupSummary.samples[0],
            repository: FakeGroupsRepository(failing: scenario == .offline),
            profiles: FixedJoinProfile(),
            session: FixedSession(isSignedIn: true)
        )
    }
}
