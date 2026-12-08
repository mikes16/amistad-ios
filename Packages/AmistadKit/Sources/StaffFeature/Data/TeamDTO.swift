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
