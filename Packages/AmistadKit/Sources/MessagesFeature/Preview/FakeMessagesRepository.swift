import AmistadCore
import Foundation

/// Los mensajes sin red, para vistas previas y pruebas.
public actor FakeMessagesRepository: MessagesRepository {
    private let all: [MessageSummary]
    private let pageSize: Int
    private let error: AppError?

    /// Lo que se pidió, en orden.
    public private(set) var requests: [(cursor: String?, kind: MessageKind)] = []

    /// - Parameter failing: si es `true`, todo falla sin conexión.
    public init(messages: [MessageSummary] = MessageSummary.samples, pageSize: Int = 20, failing: Bool = false) {
        all = messages
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    public func messages(after cursor: String?, kind: MessageKind) async throws -> Page<MessageSummary> {
        requests.append((cursor, kind))
        if let error { throw error }
        return Page(slicing: all.filter { $0.kind == kind }, first: pageSize, after: cursor)
    }
}

public extension MessagesViewModel {
    static func preview(_ scenario: PreviewScenario = .samples) -> MessagesViewModel {
        let repository = FakeMessagesRepository(
            messages: scenario == .empty ? [] : MessageSummary.samples,
            failing: scenario == .offline
        )
        return MessagesViewModel(repository: repository, now: { Sample.now })
    }
}
