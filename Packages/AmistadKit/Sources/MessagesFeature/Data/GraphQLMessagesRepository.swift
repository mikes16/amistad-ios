import AmistadAPI
import AmistadCore
import Foundation

/// Los mensajes contra la API de GraphQL.
struct GraphQLMessagesRepository: MessagesRepository {
    let api: GraphQLClient
    /// Mensajes por página.
    var pageSize = 20

    func messages(after cursor: String?, kind: MessageKind) async throws -> Page<MessageSummary> {
        var variables: [String: JSONValue] = ["first": .int(pageSize)]
        if let cursor { variables["after"] = .string(cursor) }
        if kind != .unknown { variables["kind"] = .string(kind.rawValue) }
        return try await api.perform(Operations.messages, variables: variables).messages.toDomain { $0.toDomain() }
    }
}

/// Las operaciones de Mensajes. Su texto vive en `Data/Operations`.
enum Operations {
    static let messages = GraphQLOperation<MessagesResponse>("Messages", bundle: .module)
}
