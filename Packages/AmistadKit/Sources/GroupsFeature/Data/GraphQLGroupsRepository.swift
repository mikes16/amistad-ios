import AmistadAPI
import AmistadCore
import Foundation

/// El directorio de grupos, un grupo y pedir unirse, contra la API de GraphQL.
struct GraphQLGroupsRepository: GroupsRepository {
    let api: GraphQLClient
    /// Grupos por página.
    var pageSize = 50

    func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary> {
        var variables: [String: JSONValue] = ["first": .int(pageSize)]
        if let cursor { variables["after"] = .string(cursor) }
        if let type = filter.type, type != .unknown { variables["type"] = .string(type.rawValue) }
        if let zone = filter.zone { variables["zone"] = .string(zone) }
        return try await api.perform(Operations.groups, variables: variables).groups.toDomain { $0.toDomain() }
    }

    func group(id: GroupSummary.ID) async throws -> GroupDetail {
        try await api.perform(Operations.group, variables: ["id": .string(id)]).group.toDomain()
    }

    /// Sin `Idempotency-Key`: la API no la pide aquí (una solicitud repetida contesta lo mismo y no crea otra). Si la
    /// API dice que falta el celular (`validation_failed` en `input.phone`), lanza `JoinPhoneRejected` con su mensaje.
    func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String {
        var input: [String: JSONValue] = ["groupId": .string(groupId)]
        if let name { input["name"] = .string(name) }
        if let phone { input["phone"] = .string(phone) }
        do {
            return try await api.perform(Operations.requestToJoinGroup, variables: ["input": .object(input)])
                .requestToJoinGroup.message
        } catch let error as APIError {
            if let message = error.fieldMessages["input.phone"] { throw JoinPhoneRejected(message: message) }
            throw error
        }
    }
}

/// Las operaciones de Grupos. Su texto vive en `Data/Operations`.
enum Operations {
    static let groups = GraphQLOperation<GroupsResponse>("Groups", bundle: .module)
    static let group = GraphQLOperation<GroupResponse>("Group", bundle: .module)
    static let requestToJoinGroup = GraphQLOperation<RequestToJoinGroupResponse>("RequestToJoinGroup", bundle: .module)
}
