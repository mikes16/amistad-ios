import AmistadAPI
import AmistadCore
import Foundation

/// Los mensajes y las series contra la API de GraphQL.
struct GraphQLMessagesRepository: MessagesRepository {
    let api: GraphQLClient
    /// Mensajes (y series) por página.
    var pageSize = 20

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        var variables: [String: JSONValue] = ["first": .int(pageSize)]
        if let cursor { variables["after"] = .string(cursor) }
        if kind != .unknown { variables["kind"] = .string(kind.rawValue) }
        if let search { variables["search"] = .string(search) }
        return try await api.perform(Operations.messages, variables: variables).messages.toDomain { $0.toDomain() }
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail {
        try await api.perform(Operations.message, variables: ["id": .string(id)]).message.toDomain()
    }

    func series(id: Series.ID) async throws -> Series {
        try await api.perform(Operations.series, variables: ["id": .string(id)]).series.toDomain()
    }

    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> {
        var variables: [String: JSONValue] = ["first": .int(pageSize)]
        if let cursor { variables["after"] = .string(cursor) }
        return try await api.perform(Operations.seriesList, variables: variables).seriesList.toDomain { $0.toDomain() }
    }
}

/// Las operaciones de Mensajes. Su texto vive en `Data/Operations`.
enum Operations {
    static let messages = GraphQLOperation<MessagesResponse>("Messages", bundle: .module)
    static let message = GraphQLOperation<MessageResponse>("Message", bundle: .module)
    static let series = GraphQLOperation<SeriesResponse>("Series", bundle: .module)
    static let seriesList = GraphQLOperation<SeriesListResponse>("SeriesList", bundle: .module)
}
