@testable import AmistadAPI
import AmistadCore
import Foundation
import Testing
@testable import FamilyFeature

/// Decodifica una respuesta de ejemplo con el DTO de su operación.
private func response<Response: Decodable>(_ name: String, as type: Response.Type) throws -> Response {
    try GraphQLClient.decode(Response.self, from: sample(name), status: 200)
}

@Suite("Familia: lo que manda la API")
struct FamilyMappingTests {
    @Test func theFamilyMarksMeAndKeepsItsOrder() throws {
        let family = try #require(try response("FamilyMembers.full", as: FamilyMembersResponse.self).toDomain())
        #expect(family.id == "family_1")
        let first = try #require(family.members.first)
        #expect(first.personId == "familymember_1")
        #expect(first.name == "FamilyMember.name")
        #expect(first.person.role == .adult)
        #expect(first.person.relationship == .child)
        #expect(first.person.birthDate == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(first.hasAccount)
        #expect(!first.isMe, "Mi persona es otra (`me_1`)")
        // Con cuenta no tiene invitación que cancelar, aunque llegara una.
        #expect(first.invitation == nil)

        // Sin familia: `nil`.
        #expect(try response("FamilyMembers.minimal", as: FamilyMembersResponse.self).toDomain() == nil)
    }

    @Test func meAndAPendingInvitation() throws {
        let json = #"""
        {"data":{"me":{"personId":"p_1"},"family":{"id":"f_1","members":[
          {"personId":"p_1","name":"Daniel","role":"adult","relationship":"self","birthDate":null,"hasAccount":true,"invitation":null},
          {"personId":"p_2","name":"Ana","role":"adult","relationship":"spouse","birthDate":null,"hasAccount":false,
           "invitation":{"id":"inv_1","expiresAt":"2026-12-15T11:00:00-06:00"}},
          {"personId":"p_3","name":"Sofía","role":"teen","relationship":"cousin","birthDate":"2018-07-21","hasAccount":false,"invitation":null}
        ]}}}
        """#
        let family = try #require(try GraphQLClient.decode(FamilyMembersResponse.self, from: Data(json.utf8), status: 200).toDomain())
        #expect(family.members.map(\.isMe) == [true, false, false])
        #expect(family.members[0].person.relationship == .founder)
        #expect(family.members[1].invitation?.id == "inv_1")
        #expect(family.members[1].isInvitable)
        // Lo que esta versión de la app no conoce no rompe la lista.
        #expect(family.members[2].person.role == .unknown)
        #expect(family.members[2].person.relationship == .unknown)
        #expect(family.members[2].person.birthDate == CalendarDay(year: 2018, month: 7, day: 21))
    }

    @Test func addedAndUpdatedMembersAreNeverMe() throws {
        for name in ["AddFamilyMember.full", "AddFamilyMember.minimal"] {
            let added = try response(name, as: AddFamilyMemberResponse.self).addFamilyMember.toDomain()
            #expect(added.personId == "familymember_1")
            #expect(!added.isMe)
        }
        let minimal = try response("UpdateFamilyMember.minimal", as: UpdateFamilyMemberResponse.self).updateFamilyMember.toDomain()
        #expect(minimal.person.birthDate == nil)
        #expect(minimal.invitation == nil)
        let full = try response("UpdateFamilyMember.full", as: UpdateFamilyMemberResponse.self).updateFamilyMember.toDomain()
        #expect(full.person.birthDate != nil)
    }

    @Test func removingHasTwoOutcomes() throws {
        for name in ["RemoveFamilyMember.Family.full", "RemoveFamilyMember.Family.minimal"] {
            #expect(try response(name, as: RemoveFamilyMemberResponse.self).toDomain() == .removed)
        }
        for name in ["RemoveFamilyMember.HasActiveRegistrations.full", "RemoveFamilyMember.HasActiveRegistrations.minimal"] {
            #expect(try response(name, as: RemoveFamilyMemberResponse.self).toDomain() == .blocked(ActivePlaces(
                message: "HasActiveRegistrations.message",
                registrationIds: ["hasactiveregistrations_1"],
                waitlistEntryIds: ["hasactiveregistrations_1"]
            )))
        }
    }

    @Test func aCreatedInvitationBringsItsLinkOnce() throws {
        for name in ["CreateFamilyInvitation.full", "CreateFamilyInvitation.minimal"] {
            let created = try response(name, as: CreateFamilyInvitationResponse.self).toDomain()
            #expect(created.invitation.id == "familyinvitation_1")
            #expect(created.link.absoluteString == "https://example.org/createdfamilyinvitation/link")
        }
        let broken = #"{"data":{"createFamilyInvitation":{"invitation":{"id":"i","expiresAt":"2026-12-13T11:00:00-06:00"},"link":""}}}"#
        #expect(throws: APIError.self) {
            try GraphQLClient.decode(CreateFamilyInvitationResponse.self, from: Data(broken.utf8), status: 200).toDomain()
        }
    }

    @Test func cancellingHasTwoOutcomes() throws {
        for name in ["CancelFamilyInvitation.FamilyInvitation.full", "CancelFamilyInvitation.FamilyInvitation.minimal"] {
            #expect(try response(name, as: CancelFamilyInvitationResponse.self).toDomain() == .cancelled)
        }
        for name in ["CancelFamilyInvitation.InvitationExpired.full", "CancelFamilyInvitation.InvitationExpired.minimal"] {
            #expect(try response(name, as: CancelFamilyInvitationResponse.self).toDomain() == .alreadyUsed("InvitationExpired.message"))
        }
    }

    @Test func leavingHasTwoOutcomes() throws {
        for name in ["LeaveFamily.Family.full", "LeaveFamily.Family.minimal"] {
            #expect(try response(name, as: LeaveFamilyResponse.self).toDomain() == .left)
        }
        for name in ["LeaveFamily.LastAdultInFamily.full", "LeaveFamily.LastAdultInFamily.minimal"] {
            #expect(try response(name, as: LeaveFamilyResponse.self).toDomain() == .lastAdult("LastAdultInFamily.message"))
        }
    }

    @Test func thePreviewOrNothing() throws {
        let preview = try #require(try response("FamilyInvitation.full", as: FamilyInvitationResponse.self).toDomain())
        #expect(preview.inviterName == "FamilyInvitationPreview.inviterName")
        #expect(preview.invitedName == "FamilyInvitationPreview.invitedName")
        #expect(preview.registrationsToShare == 1)
        #expect(try response("FamilyInvitation.minimal", as: FamilyInvitationResponse.self).toDomain() == nil)
    }

    @Test func acceptingHasFourOutcomes() throws {
        for name in ["AcceptFamilyInvitation.Family.full", "AcceptFamilyInvitation.Family.minimal"] {
            guard case .joined(let family) = try response(name, as: AcceptFamilyInvitationResponse.self).toDomain() else {
                Issue.record("Se esperaba .joined en \(name)")
                continue
            }
            #expect(family.id == "family_1")
            #expect(family.members.map(\.name) == ["FamilyMember.name"])
            #expect(family.members.allSatisfy { !$0.isMe })
        }
        for kind in ["full", "minimal"] {
            #expect(try response("AcceptFamilyInvitation.AlreadyInFamily.\(kind)", as: AcceptFamilyInvitationResponse.self).toDomain()
                == .alreadyInFamily("AlreadyInFamily.message"))
            #expect(try response("AcceptFamilyInvitation.AlreadyRegistered.\(kind)", as: AcceptFamilyInvitationResponse.self).toDomain()
                == .alreadyRegistered("AlreadyRegistered.message"))
            #expect(try response("AcceptFamilyInvitation.InvitationExpired.\(kind)", as: AcceptFamilyInvitationResponse.self).toDomain()
                == .expired("InvitationExpired.message"))
        }
    }

    @Test func anUnknownResultIsNotAGuess() throws {
        let remove = #"{"data":{"removeFamilyMember":{"__typename":"AlgoNuevo"}}}"#
        #expect(throws: APIError.self) {
            try GraphQLClient.decode(RemoveFamilyMemberResponse.self, from: Data(remove.utf8), status: 200).toDomain()
        }
        let cancel = #"{"data":{"cancelFamilyInvitation":{"__typename":"AlgoNuevo"}}}"#
        #expect(throws: APIError.self) {
            try GraphQLClient.decode(CancelFamilyInvitationResponse.self, from: Data(cancel.utf8), status: 200).toDomain()
        }
        let leave = #"{"data":{"leaveFamily":{"__typename":"AlgoNuevo"}}}"#
        #expect(throws: APIError.self) {
            try GraphQLClient.decode(LeaveFamilyResponse.self, from: Data(leave.utf8), status: 200).toDomain()
        }
        let accept = #"{"data":{"acceptFamilyInvitation":{"__typename":"AlgoNuevo"}}}"#
        #expect(throws: APIError.self) {
            try GraphQLClient.decode(AcceptFamilyInvitationResponse.self, from: Data(accept.utf8), status: 200).toDomain()
        }
    }
}

/// Respuestas reales del backend local para lo que cambió en el 9a: Bruno, con un registro propio, ve la invitación de
/// Ana, la acepta (con su llave, con la misma y otra vez) y sale.
@Suite("Familia: respuestas reales del paso 9a")
struct RealFamilyResponsesTests {
    private func real<Response: Decodable>(_ name: String, as type: Response.Type) throws -> Response {
        try GraphQLClient.decode(Response.self, from: sample("Real/\(name)"), status: 200)
    }

    @Test func withASessionThePreviewSaysHowManyRegistrationsWouldBeShared() throws {
        let signedIn = try #require(try real("FamilyInvitation.con-sesion", as: FamilyInvitationResponse.self).toDomain())
        #expect(signedIn.registrationsToShare == 1)
        #expect(signedIn.inviterName == "Ana Prueba")
        let signedOut = try #require(try real("FamilyInvitation.sin-sesion", as: FamilyInvitationResponse.self).toDomain())
        #expect(signedOut.registrationsToShare == nil)
    }

    @Test func acceptingAgainAnswersTheFamily() throws {
        for name in ["AcceptFamilyInvitation.Family", "AcceptFamilyInvitation.misma-llave", "AcceptFamilyInvitation.otra-vez"] {
            guard case .joined(let family) = try real(name, as: AcceptFamilyInvitationResponse.self).toDomain() else {
                Issue.record("\(name): debía ser la familia")
                continue
            }
            #expect(family.members.contains { $0.name == "Bruno Prueba" }, "\(name): se queda el nombre de mi perfil")
        }
    }

    @Test func leavingWithTheSameKeyAnswersTheSame() throws {
        #expect(try real("LeaveFamily.Family", as: LeaveFamilyResponse.self).toDomain() == .left)
        #expect(try real("LeaveFamily.misma-llave", as: LeaveFamilyResponse.self).toDomain() == .left)
    }
}
