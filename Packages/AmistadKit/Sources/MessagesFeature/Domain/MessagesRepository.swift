import AmistadCore
import Foundation

/// Los mensajes del canal.
public protocol MessagesRepository: Sendable {
    /// Una página de mensajes de un tipo, del más reciente al más antiguo.
    func messages(after cursor: String?, kind: MessageKind) async throws -> Page<MessageSummary>
}
