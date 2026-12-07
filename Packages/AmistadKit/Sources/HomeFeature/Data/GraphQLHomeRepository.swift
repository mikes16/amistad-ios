import AmistadAPI
import AmistadCore
import Foundation

/// Inicio contra la API de GraphQL.
struct GraphQLHomeRepository: HomeRepository {
    let api: GraphQLClient

    func feed(from day: CalendarDay) async throws -> HomeFeed {
        try await api.perform(Operations.home, variables: ["from": .string(day.iso)]).toDomain()
    }

    func mine() async throws -> HomeMine {
        try await api.perform(Operations.homeMine).toDomain()
    }
}

/// Las operaciones de Inicio. Su texto vive en `Data/Operations`.
enum Operations {
    static let home = GraphQLOperation<HomeDTO>("Home", bundle: .module)
    static let homeMine = GraphQLOperation<HomeMineDTO>("HomeMine", bundle: .module)
}
