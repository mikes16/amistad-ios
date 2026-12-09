import AmistadAPI
import AmistadCore
import Foundation

/// Mi familia contra la API de GraphQL.
///
/// Las seis mutaciones llevan `Idempotency-Key` (desde el 9a; la API la acepta, opcional).
struct GraphQLFamilyRepository: FamilyRepository {
    let api: GraphQLClient

    func family() async throws -> Family? {
        try await api.perform(Operations.familyMembers).toDomain()
    }

    func add(_ member: NewMember, idempotencyKey: UUID) async throws -> Family.Member {
        var input: [String: JSONValue] = [
            "name": .string(member.name),
            "role": .string(member.role.rawValue),
            "relationship": .string(member.relationship.rawValue),
        ]
        if let birthDate = member.birthDate { input["birthDate"] = .string(birthDate.iso) }
        return try await rejecting {
            try await api.perform(Operations.addFamilyMember, variables: ["input": .object(input)], idempotencyKey: idempotencyKey)
                .addFamilyMember.toDomain()
        }
    }

    func update(_ personId: String, changes: MemberChanges, idempotencyKey: UUID) async throws -> Family.Member {
        var input: [String: JSONValue] = ["personId": .string(personId)]
        if let name = changes.name { input["name"] = .string(name) }
        if let role = changes.role { input["role"] = .string(role.rawValue) }
        if let relationship = changes.relationship { input["relationship"] = .string(relationship.rawValue) }
        switch changes.birthDate {
        case .set(let day): input["birthDate"] = .string(day.iso)
        // `null` la borra; lo que no se manda no cambia.
        case .clear: input["birthDate"] = .null
        case nil: break
        }
        return try await rejecting {
            try await api.perform(Operations.updateFamilyMember, variables: ["input": .object(input)], idempotencyKey: idempotencyKey)
                .updateFamilyMember.toDomain()
        }
    }

    func remove(_ personId: String, idempotencyKey: UUID) async throws -> MemberRemoval {
        try await rejecting {
            try await api.perform(Operations.removeFamilyMember, variables: ["personId": .string(personId)], idempotencyKey: idempotencyKey)
                .toDomain()
        }
    }

    func invite(_ personId: String, idempotencyKey: UUID) async throws -> CreatedInvitation {
        try await rejecting {
            try await api.perform(Operations.createFamilyInvitation, variables: ["personId": .string(personId)], idempotencyKey: idempotencyKey)
                .toDomain()
        }
    }

    func cancelInvitation(id: String) async throws -> InvitationCancellation {
        try await api.perform(Operations.cancelFamilyInvitation, variables: ["id": .string(id)]).toDomain()
    }

    func leave(idempotencyKey: UUID) async throws -> LeaveOutcome {
        try await api.perform(Operations.leaveFamily, idempotencyKey: idempotencyKey).toDomain()
    }

    func invitation(token: String) async throws -> InvitationPreview? {
        try await api.perform(Operations.familyInvitation, variables: ["token": .string(token)]).toDomain()
    }

    func accept(token: String, idempotencyKey: UUID) async throws -> AcceptOutcome {
        try await api.perform(Operations.acceptFamilyInvitation, variables: ["token": .string(token)], idempotencyKey: idempotencyKey)
            .toDomain()
    }

    /// Los datos que la API no aceptó, por campo: `MemberRejected`. Si ninguno es de un dato que la pantalla
    /// muestra, el error sigue como llegó (se ve el mensaje general).
    private func rejecting<Value>(_ body: () async throws -> Value) async throws -> Value {
        do {
            return try await body()
        } catch let error as APIError {
            var fields: [MemberField: String] = [:]
            for (path, message) in error.fieldMessages {
                guard let field = Self.field(path), fields[field] == nil else { continue }
                fields[field] = message
            }
            if fields.isEmpty { throw error }
            throw MemberRejected(fields: fields)
        }
    }

    /// El dato de la pantalla al que se refiere una ruta de la API (`input.name`, `personId`).
    static func field(_ path: String) -> MemberField? {
        switch path {
        case "input.name": .name
        case "input.role": .role
        case "input.relationship": .relationship
        case "input.birthDate": .birthDate
        case "personId", "input.personId": .person
        default: nil
        }
    }
}

/// Las operaciones de Familia. Su texto vive en `Data/Operations`.
enum Operations {
    static let familyMembers = GraphQLOperation<FamilyMembersResponse>("FamilyMembers", bundle: .module)
    static let addFamilyMember = GraphQLOperation<AddFamilyMemberResponse>("AddFamilyMember", bundle: .module)
    static let updateFamilyMember = GraphQLOperation<UpdateFamilyMemberResponse>("UpdateFamilyMember", bundle: .module)
    static let removeFamilyMember = GraphQLOperation<RemoveFamilyMemberResponse>("RemoveFamilyMember", bundle: .module)
    static let createFamilyInvitation = GraphQLOperation<CreateFamilyInvitationResponse>("CreateFamilyInvitation", bundle: .module)
    static let cancelFamilyInvitation = GraphQLOperation<CancelFamilyInvitationResponse>("CancelFamilyInvitation", bundle: .module)
    static let leaveFamily = GraphQLOperation<LeaveFamilyResponse>("LeaveFamily", bundle: .module)
    static let familyInvitation = GraphQLOperation<FamilyInvitationResponse>("FamilyInvitation", bundle: .module)
    static let acceptFamilyInvitation = GraphQLOperation<AcceptFamilyInvitationResponse>("AcceptFamilyInvitation", bundle: .module)
}
