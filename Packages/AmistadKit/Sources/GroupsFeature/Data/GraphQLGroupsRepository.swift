import AmistadAPI
import AmistadCore
import Foundation

/// El directorio de grupos contra la API de GraphQL.
struct GraphQLGroupsRepository: GroupsRepository {
    let api: GraphQLClient
    /// Grupos por página.
    var pageSize = 50

    func groups(after cursor: String?) async throws -> Page<GroupSummary> {
        var variables: [String: JSONValue] = ["first": .int(pageSize)]
        if let cursor { variables["after"] = .string(cursor) }
        return try await api.perform(Operations.groups, variables: variables).groups.toDomain { $0.toDomain() }
    }
}

/// Las operaciones de Grupos. Su texto vive en `Data/Operations`.
enum Operations {
    static let groups = GraphQLOperation<GroupsResponse>("Groups", bundle: .module)
}
