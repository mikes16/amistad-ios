import AmistadAPI
import AmistadCore
import Foundation

/// Mi cuenta contra la API de GraphQL.
struct GraphQLAccountRepository: AccountRepository {
    let api: GraphQLClient

    func me() async throws -> Me {
        try await api.perform(Operations.me).me.toDomain()
    }
}

/// Las operaciones de Cuenta. Su texto vive en `Data/Operations`.
enum Operations {
    static let me = GraphQLOperation<MeResponse>("Me", bundle: .module)
}
