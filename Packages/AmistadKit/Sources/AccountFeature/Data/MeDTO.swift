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

    func toDomain() -> Me {
        Me(personId: personId, name: name, email: email, phone: phone, birthDate: birthDate?.value)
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

/// Respuesta de `AccountDeletionCheck`: mi persona, mi familia y mis registros próximos.
struct AccountDeletionCheckResponse: Decodable, Sendable {
    let me: CheckedMe
    let registrations: [CheckedRegistration]

    struct CheckedMe: Decodable, Sendable {
        let personId: String
        let family: Family?
    }

    struct Family: Decodable, Sendable {
        let members: [Member]
    }

    struct Member: Decodable, Sendable {
        let personId: String
        let hasAccount: Bool
    }

    struct CheckedRegistration: Decodable, Sendable {
        let id: String
        let status: String
        let event: Event
        let attendees: [Attendee]
    }

    struct Event: Decodable, Sendable {
        let cancelled: Bool
    }

    struct Attendee: Decodable, Sendable {
        let personId: String?
        let active: Bool
    }

    /// Los estados que ocupan lugar para la API al borrar la cuenta (`ACTIVE_REGISTRATION_STATUSES`). Uno que esta
    /// versión no conozca no cuenta: lo que no se sabe lo dice la API al borrar.
    static let holdingPlaces: Set<String> = ["pending_payment", "confirmed", "waitlisted"]

    func toDomain() -> DeletionCheck {
        DeletionCheck(
            personId: me.personId,
            othersHaveAccount: (me.family?.members ?? []).filter { $0.personId != me.personId }.map(\.hasAccount),
            registrations: registrations.map { registration in
                DeletionCheck.Registration(
                    id: registration.id,
                    holdsPlaces: Self.holdingPlaces.contains(registration.status) && !registration.event.cancelled,
                    peopleWithPlace: Set(registration.attendees.filter(\.active).compactMap(\.personId))
                )
            }
        )
    }
}
