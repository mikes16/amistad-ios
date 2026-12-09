import AmistadAPI
import AmistadCore
import Foundation

/// Alguien del equipo, como lo dan `StaffPermissions` y `StaffSetPermissions`.
struct TeamMemberDTO: Decodable, Sendable {
    let person: PersonRefDTO
    let isMe: Bool
    let grants: [TeamGrantDTO]

    struct TeamGrantDTO: Decodable, Sendable {
        let id: String
        let permission: String
        let dayId: String?
        let sessionId: String?
        let expiresAt: Date?
        /// El vencimiento como llegó, para regresarlo igual.
        let expiresAtText: String?
        let expired: Bool
        let editable: Bool
        let grantedBy: PersonRefDTO

        private enum CodingKeys: String, CodingKey {
            case id, permission, dayId, sessionId, expiresAt, expired, editable, grantedBy
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            permission = try container.decode(String.self, forKey: .permission)
            dayId = try container.decodeIfPresent(String.self, forKey: .dayId)
            sessionId = try container.decodeIfPresent(String.self, forKey: .sessionId)
            expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
            expiresAtText = try container.decodeIfPresent(String.self, forKey: .expiresAt)
            expired = try container.decode(Bool.self, forKey: .expired)
            editable = try container.decode(Bool.self, forKey: .editable)
            grantedBy = try container.decode(PersonRefDTO.self, forKey: .grantedBy)
        }
    }

    func toDomain() -> TeamMember {
        TeamMember(
            personId: person.id,
            name: person.name,
            isMe: isMe,
            grants: grants.map {
                TeamGrant(
                    id: $0.id, permission: StaffPermission(apiValue: $0.permission), dayId: $0.dayId, sessionId: $0.sessionId,
                    expiresAt: $0.expiresAt, expiresAtText: $0.expiresAtText, expired: $0.expired, editable: $0.editable,
                    grantedBy: $0.grantedBy.name
                )
            }
        )
    }
}

/// Respuesta de `StaffPermissions`.
struct StaffPermissionsResponse: Decodable, Sendable {
    let staffPermissions: [TeamMemberDTO]
}

/// Respuesta de `StaffSetPermissions`.
struct StaffSetPermissionsResponse: Decodable, Sendable {
    let staffSetPermissions: TeamMemberDTO
}

/// Una solicitud de acceso, como la dan `StaffAccessRequests` y sus mutaciones.
struct TeamAccessRequestDTO: Decodable, Sendable {
    let id: String
    let person: PersonRefDTO
    let hasAccount: Bool
    let permission: String?
    let status: String
    let createdAt: Date
    let decidedAt: Date?

    func toDomain() -> TeamAccessRequest {
        TeamAccessRequest(
            id: id, personId: person.id, name: person.name, hasAccount: hasAccount,
            permission: permission.map(StaffPermission.init(apiValue:)),
            status: StaffAccessRequest.Status(apiValue: status), createdAt: createdAt, decidedAt: decidedAt
        )
    }
}

/// Respuesta de `StaffAccessRequests`.
struct StaffAccessRequestsResponse: Decodable, Sendable {
    let staffAccessRequests: [TeamAccessRequestDTO]
}

/// `AccessRequestNotPending`, que comparten aprobar y rechazar.
private struct NotPendingDTO: Decodable, Sendable {
    let message: String
    let status: String

    var decision: AccessDecision {
        .notPending(StaffAccessRequest.Status(apiValue: status), message: message)
    }
}

private enum TypenameKey: String, CodingKey {
    case typename = "__typename"
}

/// Respuesta de `StaffApproveAccessRequest`: la unión `StaffApproveAccessRequestResult`.
struct StaffApproveAccessRequestResponse: Decodable, Sendable {
    let staffApproveAccessRequest: ResultDTO

    struct ApprovedDTO: Decodable, Sendable {
        let request: TeamAccessRequestDTO
        let member: TeamMemberDTO
    }

    enum ResultDTO: Decodable, Sendable {
        case decided(AccessDecision)
        case unknown(String)

        init(from decoder: Decoder) throws {
            let typename = try decoder.container(keyedBy: TypenameKey.self).decode(String.self, forKey: .typename)
            switch typename {
            case "StaffAccessRequestApproved":
                let approved = try ApprovedDTO(from: decoder)
                self = .decided(.approved(approved.request.toDomain(), member: approved.member.toDomain()))
            case "AccessRequestNotPending":
                self = .decided(try NotPendingDTO(from: decoder).decision)
            default:
                self = .unknown(typename)
            }
        }
    }

    func toDomain() throws -> AccessDecision {
        switch staffApproveAccessRequest {
        case .decided(let decision): return decision
        case .unknown(let typename): throw APIError.decoding("StaffApproveAccessRequestResult desconocido: \(typename)")
        }
    }
}

/// Respuesta de `StaffRejectAccessRequest`: la unión `StaffRejectAccessRequestResult`.
struct StaffRejectAccessRequestResponse: Decodable, Sendable {
    let staffRejectAccessRequest: ResultDTO

    enum ResultDTO: Decodable, Sendable {
        case decided(AccessDecision)
        case unknown(String)

        init(from decoder: Decoder) throws {
            let typename = try decoder.container(keyedBy: TypenameKey.self).decode(String.self, forKey: .typename)
            switch typename {
            case "StaffTeamAccessRequest":
                self = .decided(.rejected(try TeamAccessRequestDTO(from: decoder).toDomain()))
            case "AccessRequestNotPending":
                self = .decided(try NotPendingDTO(from: decoder).decision)
            default:
                self = .unknown(typename)
            }
        }
    }

    func toDomain() throws -> AccessDecision {
        switch staffRejectAccessRequest {
        case .decided(let decision): return decision
        case .unknown(let typename): throw APIError.decoding("StaffRejectAccessRequestResult desconocido: \(typename)")
        }
    }
}
