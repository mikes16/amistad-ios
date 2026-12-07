import AmistadCore
import Foundation

/// El directorio de grupos.
public protocol GroupsRepository: Sendable {
    func groups(after cursor: String?) async throws -> Page<GroupSummary>
}
