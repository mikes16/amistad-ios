import AmistadAPI
import AmistadCore
import Foundation

/// Mi cuenta contra la API de GraphQL.
struct GraphQLAccountRepository: AccountRepository {
    let api: GraphQLClient

    func me() async throws -> Me {
        try await api.perform(Operations.me).me.toDomain()
    }

    func updateMe(_ changes: ProfileChanges) async throws -> Me {
        try await api.perform(Operations.updateMe, variables: Self.variables(for: changes)).updateMe.toDomain()
    }

    func deleteMe() async throws -> AccountDeletion {
        try await api.perform(Operations.deleteMe).deleteMe.toDomain()
    }

    /// `UpdateMeInput` con solo lo que cambia: lo que no se manda no cambia y `null` borra el celular o la fecha.
    static func variables(for changes: ProfileChanges) -> [String: JSONValue] {
        var input: [String: JSONValue] = [:]
        if let name = changes.name {
            input["name"] = .string(name)
        }
        switch changes.phone {
        case .keep: break
        case .set(let phone): input["phone"] = .string(phone)
        case .clear: input["phone"] = .null
        }
        switch changes.birthDate {
        case .keep: break
        case .set(let day): input["birthDate"] = .string(day.iso)
        case .clear: input["birthDate"] = .null
        }
        if let language = changes.language {
            input["language"] = .string(language.rawValue)
        }
        return ["input": .object(input)]
    }
}

/// Las operaciones de Cuenta. Su texto vive en `Data/Operations`.
enum Operations {
    static let me = GraphQLOperation<MeResponse>("Me", bundle: .module)
    static let updateMe = GraphQLOperation<UpdateMeResponse>("UpdateMe", bundle: .module)
    static let deleteMe = GraphQLOperation<DeleteMeResponse>("DeleteMe", bundle: .module)
}
