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
        let expired: Bool
        let editable: Bool
        let grantedBy: PersonRefDTO
    }

    func toDomain() -> TeamMember {
        TeamMember(
            personId: person.id,
            name: person.name,
            isMe: isMe,
            grants: grants.map {
                TeamGrant(
                    id: $0.id, permission: StaffPermission(apiValue: $0.permission), dayId: $0.dayId, sessionId: $0.sessionId,
                    expiresAt: $0.expiresAt, expired: $0.expired, editable: $0.editable, grantedBy: $0.grantedBy.name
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
