import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Me`.
struct MeResponse: Decodable, Sendable {
    let me: MeDTO
}

/// Respuesta de `UpdateMe`: mi cuenta como quedó.
struct UpdateMeResponse: Decodable, Sendable {
    let updateMe: MeDTO
}

struct MeDTO: Decodable, Sendable {
    let personId: String
    let name: String
    let email: String?
    let phone: String?
    let birthDate: DayDTO?
    let language: String
    let hasStaffAccess: Bool
    let hasPanelAccess: Bool

    func toDomain() -> Me {
        Me(
            personId: personId,
            name: name,
            email: email,
            phone: phone,
            birthDate: birthDate?.value,
            // Un idioma que la app todavía no conoce cuenta como español, el de la iglesia.
            language: Language(rawValue: language) ?? .es,
            hasStaffAccess: hasStaffAccess,
            hasPanelAccess: hasPanelAccess
        )
    }
}

/// Respuesta de `DeleteMe`.
struct DeleteMeResponse: Decodable, Sendable {
    let deleteMe: DeleteMeResultDTO
}

/// La unión `DeleteMeResult`: se lee por `__typename`.
enum DeleteMeResultDTO: Decodable, Sendable {
    case accountDeleted(deletedAt: Date)
    case hasActiveRegistrations(registrationIds: [String], waitlistEntryIds: [String])
    /// Un resultado que esta versión de la app no conoce.
    case unknown(String)

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case deletedAt, registrationIds, waitlistEntryIds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typename = try container.decode(String.self, forKey: .typename)
        switch typename {
        case "AccountDeleted":
            self = .accountDeleted(deletedAt: try container.decode(Date.self, forKey: .deletedAt))
        case "HasActiveRegistrations":
            self = .hasActiveRegistrations(
                registrationIds: try container.decode([String].self, forKey: .registrationIds),
                waitlistEntryIds: try container.decode([String].self, forKey: .waitlistEntryIds)
            )
        default:
            self = .unknown(typename)
        }
    }

    func toDomain() throws -> AccountDeletion {
        switch self {
        case .accountDeleted:
            return .deleted
        case .hasActiveRegistrations(let registrations, let waitlist):
            return .blocked(registrations: registrations.count, waitlistEntries: waitlist.count)
        case .unknown(let typename):
            throw APIError.decoding("DeleteMeResult desconocido: \(typename)")
        }
    }
}
