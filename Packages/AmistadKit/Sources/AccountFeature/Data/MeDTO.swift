import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Me`.
struct MeResponse: Decodable, Sendable {
    let me: MeDTO
}

struct MeDTO: Decodable, Sendable {
    let personId: String
    let name: String
    let email: String?
    let phone: String?
    let language: String
    let hasStaffAccess: Bool
    let hasPanelAccess: Bool

    func toDomain() -> Me {
        Me(
            personId: personId,
            name: name,
            email: email,
            phone: phone,
            language: language,
            hasStaffAccess: hasStaffAccess,
            hasPanelAccess: hasPanelAccess
        )
    }
}
