import AmistadAPI
import AmistadCore
import Foundation

/// Mi cuenta contra la API de GraphQL.
struct GraphQLAccountRepository: AccountRepository {
    let api: GraphQLClient

    func me() async throws -> Me {
        try await api.perform(Operations.me).me.toDomain()
    }

    /// Si la API no acepta un dato (`validation_failed` en `input.name`, `input.phone` o `input.birthDate`), lanza
    /// `ProfileRejected` con su mensaje, para mostrarlo junto a su campo.
    func updateMe(_ changes: ProfileChanges) async throws -> Me {
        do {
            return try await api.perform(Operations.updateMe, variables: Self.variables(for: changes)).updateMe.toDomain()
        } catch let error as APIError {
            var fields: [ProfileField: String] = [:]
            for (path, message) in error.fieldMessages {
                switch path {
                case "input.name": fields[.name] = message
                case "input.phone": fields[.phone] = message
                case "input.birthDate": fields[.birthDate] = message
                default: break
                }
            }
            if fields.isEmpty { throw error }
            throw ProfileRejected(fields: fields)
        }
    }

    /// Sin `Idempotency-Key`: no crea nada. El código de Apple va solo en esta petición: no se guarda ni se escribe.
    func deleteMe(appleAuthorizationCode: AppleAuthorizationCode?) async throws -> AccountDeletion {
        let variables: [String: JSONValue] = appleAuthorizationCode.map { ["appleAuthorizationCode": .string($0.value)] } ?? [:]
        return try await api.perform(Operations.deleteMe, variables: variables).deleteMe.toDomain()
    }

    func deletionCheck() async throws -> DeletionCheck {
        try await api.perform(Operations.accountDeletionCheck).toDomain()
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
        return ["input": .object(input)]
    }
}

/// Las operaciones de Cuenta. Su texto vive en `Data/Operations`.
enum Operations {
    static let me = GraphQLOperation<MeResponse>("Me", bundle: .module)
    static let updateMe = GraphQLOperation<UpdateMeResponse>("UpdateMe", bundle: .module)
    static let deleteMe = GraphQLOperation<DeleteMeResponse>("DeleteMe", bundle: .module)
    static let accountDeletionCheck = GraphQLOperation<AccountDeletionCheckResponse>("AccountDeletionCheck", bundle: .module)
    static let serviceStatus = GraphQLOperation<ServiceStatusResponse>("ServiceStatus", bundle: .module)
}
