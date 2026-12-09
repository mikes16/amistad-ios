import AmistadAPI
import AmistadCore
import Foundation

/// Un miembro, como lo dan `FamilyMembers`, `AddFamilyMember` y `UpdateFamilyMember` (y, sin invitación,
/// `AcceptFamilyInvitation`).
struct MemberDTO: Decodable, Sendable {
    let personId: String
    let name: String
    let role: String
    let relationship: String
    let birthDate: DayDTO?
    let hasAccount: Bool
    /// `AcceptFamilyInvitation` no la pide.
    let invitation: InvitationDTO?

    struct InvitationDTO: Decodable, Sendable {
        let id: String
        let expiresAt: Date
    }

    /// - Parameter me: mi persona, si la operación la trae; sin ella, nadie soy yo.
    func toDomain(me: String? = nil) -> Family.Member {
        Family.Member(
            person: FamilyMember(
                personId: personId,
                name: name,
                role: FamilyMember.Role(rawValue: role) ?? .unknown,
                relationship: FamilyMember.Relationship(rawValue: relationship) ?? .unknown,
                birthDate: birthDate?.value,
                isMe: personId == me
            ),
            hasAccount: hasAccount,
            // Solo un adulto sin cuenta tiene invitación vigente; si llegara otra cosa, no se ofrece cancelarla.
            invitation: hasAccount ? nil : invitation.map { Family.Invitation(id: $0.id, expiresAt: $0.expiresAt) }
        )
    }
}

/// Respuesta de `FamilyMembers`.
struct FamilyMembersResponse: Decodable, Sendable {
    let me: MeDTO
    let family: FamilyDTO?

    struct MeDTO: Decodable, Sendable {
        let personId: String
    }

    struct FamilyDTO: Decodable, Sendable {
        let id: String
        let members: [MemberDTO]
    }

    func toDomain() -> Family? {
        family.map { family in
            Family(id: family.id, members: family.members.map { $0.toDomain(me: me.personId) })
        }
    }
}

/// Respuesta de `AddFamilyMember`.
struct AddFamilyMemberResponse: Decodable, Sendable {
    let addFamilyMember: MemberDTO
}

/// Respuesta de `UpdateFamilyMember`.
struct UpdateFamilyMemberResponse: Decodable, Sendable {
    let updateFamilyMember: MemberDTO
}

/// Respuesta de `RemoveFamilyMember`: la unión `RemoveFamilyMemberResult`, por `__typename`.
struct RemoveFamilyMemberResponse: Decodable, Sendable {
    let removeFamilyMember: ResultDTO

    struct ResultDTO: Decodable, Sendable {
        let typename: String
        let message: String?
        let registrationIds: [String]?
        let waitlistEntryIds: [String]?

        private enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case message, registrationIds, waitlistEntryIds
        }
    }

    func toDomain() throws -> MemberRemoval {
        let result = removeFamilyMember
        switch result.typename {
        case "Family":
            return .removed
        case "HasActiveRegistrations":
            return .blocked(ActivePlaces(
                message: result.message ?? "",
                registrationIds: result.registrationIds ?? [],
                waitlistEntryIds: result.waitlistEntryIds ?? []
            ))
        default:
            throw APIError.decoding("RemoveFamilyMemberResult desconocido: \(result.typename)")
        }
    }
}

/// Respuesta de `CreateFamilyInvitation`.
struct CreateFamilyInvitationResponse: Decodable, Sendable {
    let createFamilyInvitation: CreatedDTO

    struct CreatedDTO: Decodable, Sendable {
        let invitation: MemberDTO.InvitationDTO
        let link: String
    }

    func toDomain() throws -> CreatedInvitation {
        let created = createFamilyInvitation
        // El enlace no se escribe en el error: solo se comparte.
        guard let link = webURL(created.link) else { throw APIError.decoding("CreatedFamilyInvitation.link no es una dirección") }
        return CreatedInvitation(
            invitation: Family.Invitation(id: created.invitation.id, expiresAt: created.invitation.expiresAt),
            link: link
        )
    }
}

/// Respuesta de `CancelFamilyInvitation`: la unión `CancelFamilyInvitationResult`.
struct CancelFamilyInvitationResponse: Decodable, Sendable {
    let cancelFamilyInvitation: UserErrorUnionDTO

    func toDomain() throws -> InvitationCancellation {
        let result = cancelFamilyInvitation
        switch result.typename {
        case "FamilyInvitation": return .cancelled
        case "InvitationExpired": return .alreadyUsed(result.message ?? "")
        default: throw APIError.decoding("CancelFamilyInvitationResult desconocido: \(result.typename)")
        }
    }
}

/// Respuesta de `LeaveFamily`: la unión `LeaveFamilyResult`.
struct LeaveFamilyResponse: Decodable, Sendable {
    let leaveFamily: UserErrorUnionDTO

    func toDomain() throws -> LeaveOutcome {
        let result = leaveFamily
        switch result.typename {
        case "Family": return .left
        case "LastAdultInFamily": return .lastAdult(result.message ?? "")
        default: throw APIError.decoding("LeaveFamilyResult desconocido: \(result.typename)")
        }
    }
}

/// Una unión de un resultado y errores de usuario: el tipo y, si es un error, su texto.
struct UserErrorUnionDTO: Decodable, Sendable {
    let typename: String
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case message
    }
}

/// Respuesta de `FamilyInvitation`.
struct FamilyInvitationResponse: Decodable, Sendable {
    let familyInvitation: PreviewDTO?

    struct PreviewDTO: Decodable, Sendable {
        let inviterName: String
        let invitedName: String
        let expiresAt: Date
        /// Desde el 9a; opcional para leer las respuestas guardadas de antes.
        let registrationsToShare: Int?
    }

    func toDomain() -> InvitationPreview? {
        familyInvitation.map {
            InvitationPreview(
                inviterName: $0.inviterName, invitedName: $0.invitedName, expiresAt: $0.expiresAt,
                registrationsToShare: $0.registrationsToShare
            )
        }
    }
}

/// Respuesta de `AcceptFamilyInvitation`: la unión `AcceptFamilyInvitationResult`.
struct AcceptFamilyInvitationResponse: Decodable, Sendable {
    let acceptFamilyInvitation: ResultDTO

    struct ResultDTO: Decodable, Sendable {
        let typename: String
        let id: String?
        let members: [MemberDTO]?
        let message: String?

        private enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case id, members, message
        }
    }

    func toDomain() throws -> AcceptOutcome {
        let result = acceptFamilyInvitation
        switch result.typename {
        case "Family":
            guard let id = result.id, let members = result.members else {
                throw APIError.decoding("Family sin id o sin miembros")
            }
            return .joined(Family(id: id, members: members.map { $0.toDomain() }))
        case "AlreadyInFamily":
            return .alreadyInFamily(result.message ?? "")
        case "AlreadyRegistered":
            return .alreadyRegistered(result.message ?? "")
        case "InvitationExpired":
            return .expired(result.message ?? "")
        default:
            throw APIError.decoding("AcceptFamilyInvitationResult desconocido: \(result.typename)")
        }
    }
}
