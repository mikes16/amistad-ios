import AmistadCore
import Foundation

/// El directorio sin red, para vistas previas y pruebas.
public actor FakeGroupsRepository: GroupsRepository {
    private let all: [GroupSummary]
    private let pageSize: Int
    private let error: AppError?

    /// Los cursores que se pidieron, en orden.
    public private(set) var requestedCursors: [String?] = []

    /// - Parameter failing: si es `true`, todo falla sin conexión.
    public init(groups: [GroupSummary] = GroupSummary.samples, pageSize: Int = 50, failing: Bool = false) {
        all = groups
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    public func groups(after cursor: String?) async throws -> Page<GroupSummary> {
        requestedCursors.append(cursor)
        if let error { throw error }
        return Page(slicing: all, first: pageSize, after: cursor)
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
