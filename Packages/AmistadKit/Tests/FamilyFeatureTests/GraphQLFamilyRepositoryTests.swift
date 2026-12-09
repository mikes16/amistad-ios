import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import FamilyFeature

/// Un error de validación como lo manda la API (`AppError.validation`).
private func validation(_ fields: [(String, String)]) -> Data {
    let list = fields.map { #"{"field":"\#($0.0)","message":"\#($0.1)"}"# }.joined(separator: ",")
    return Data(#"{"errors":[{"message":"Datos inválidos","extensions":{"code":"validation_failed","fields":[\#(list)]}}]}"#.utf8)
}

/// La llave de idempotencia de las pruebas.
private let key = UUID(uuidString: "6f1b2c3d-0000-4000-8000-0000000000f1")!

@Suite("Familia: repositorio real")
struct GraphQLFamilyRepositoryTests {
    @Test func theFamilyHasNoVariables() async throws {
        let api = RecordingAPI(responding: try sample("FamilyMembers.full"))
        let family = try await FamilyFeature.liveRepository(api: api.client).family()

        let request = try #require(api.requests.first)
        #expect(api.requests.count == 1)
        #expect(request.operationName == "FamilyMembers")
        #expect(request.query == (try Operations.familyMembers.document()))
        #expect(request.variables == [:])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(family?.members.count == 1)
    }

    @Test func addingSendsEveryFieldAndTheDateOnlyIfThereIsOne() async throws {
        let api = RecordingAPI(responding: try sample("AddFamilyMember.full"))
        let repository = FamilyFeature.liveRepository(api: api.client)

        _ = try await repository.add(NewMember(name: "Mateo", role: .child, relationship: .child, birthDate: CalendarDay(year: 2017, month: 3, day: 12)), idempotencyKey: key)
        _ = try await repository.add(NewMember(name: "Ana Torres", role: .adult, relationship: .spouse, birthDate: nil), idempotencyKey: key)

        let requests = api.requests
        #expect(requests.allSatisfy { $0.operationName == "AddFamilyMember" })
        #expect(requests[0].query == (try Operations.addFamilyMember.document()))
        // Con la llave: repetirla contesta lo mismo sin agregar a nadie dos veces.
        #expect(requests.allSatisfy { $0.header("Idempotency-Key") == key.uuidString.lowercased() })
        #expect(requests[0].variables == ["input": .object([
            "name": .string("Mateo"),
            "role": .string("child"),
            "relationship": .string("child"),
            "birthDate": .string("2017-03-12"),
        ])])
        #expect(requests[1].variables == ["input": .object([
            "name": .string("Ana Torres"),
            "role": .string("adult"),
            "relationship": .string("spouse"),
        ])])
    }

    @Test func editingSendsOnlyWhatChangesAndNullClearsTheDate() async throws {
        let api = RecordingAPI(responding: try sample("UpdateFamilyMember.full"))
        let repository = FamilyFeature.liveRepository(api: api.client)

        _ = try await repository.update("p_2", changes: MemberChanges(
            name: "Ana", role: .adult, relationship: .relative, birthDate: .set(CalendarDay(year: 1990, month: 5, day: 4))
        ), idempotencyKey: key)
        _ = try await repository.update("p_2", changes: MemberChanges(birthDate: .clear), idempotencyKey: key)
        _ = try await repository.update("p_2", changes: MemberChanges(name: "Ana T."), idempotencyKey: key)

        let requests = api.requests
        #expect(requests.allSatisfy { $0.operationName == "UpdateFamilyMember" && $0.header("Idempotency-Key") == key.uuidString.lowercased() })
        #expect(requests[0].query == (try Operations.updateFamilyMember.document()))
        #expect(requests[0].variables == ["input": .object([
            "personId": .string("p_2"),
            "name": .string("Ana"),
            "role": .string("adult"),
            "relationship": .string("relative"),
            "birthDate": .string("1990-05-04"),
        ])])
        #expect(requests[1].variables == ["input": .object(["personId": .string("p_2"), "birthDate": .null])])
        #expect(requests[2].variables == ["input": .object(["personId": .string("p_2"), "name": .string("Ana T.")])])
    }

    @Test func removingInvitingCancellingAndLeaving() async throws {
        let remove = RecordingAPI(responding: try sample("RemoveFamilyMember.Family.full"))
        #expect(try await FamilyFeature.liveRepository(api: remove.client).remove("p_3", idempotencyKey: key) == .removed)
        #expect(remove.requests.first?.operationName == "RemoveFamilyMember")
        #expect(remove.requests.first?.query == (try Operations.removeFamilyMember.document()))
        #expect(remove.requests.first?.variables == ["personId": .string("p_3")])

        let invite = RecordingAPI(responding: try sample("CreateFamilyInvitation.full"))
        let created = try await FamilyFeature.liveRepository(api: invite.client).invite("p_2", idempotencyKey: key)
        #expect(invite.requests.first?.operationName == "CreateFamilyInvitation")
        #expect(invite.requests.first?.query == (try Operations.createFamilyInvitation.document()))
        #expect(invite.requests.first?.variables == ["personId": .string("p_2")])
        #expect(created.link.absoluteString == "https://example.org/createdfamilyinvitation/link")
        // El token no se pide: basta el enlace, que se comparte una vez.
        #expect(!(try Operations.createFamilyInvitation.document()).contains("token"))

        let cancel = RecordingAPI(responding: try sample("CancelFamilyInvitation.FamilyInvitation.full"))
        #expect(try await FamilyFeature.liveRepository(api: cancel.client).cancelInvitation(id: "inv_1") == .cancelled)
        #expect(cancel.requests.first?.operationName == "CancelFamilyInvitation")
        #expect(cancel.requests.first?.variables == ["id": .string("inv_1")])

        let leave = RecordingAPI(responding: try sample("LeaveFamily.Family.full"))
        #expect(try await FamilyFeature.liveRepository(api: leave.client).leave(idempotencyKey: key) == .left)
        #expect(leave.requests.first?.operationName == "LeaveFamily")
        #expect(leave.requests.first?.variables == [:])

        for api in [remove, invite, leave] {
            #expect(api.requests.allSatisfy { $0.header("Idempotency-Key") == key.uuidString.lowercased() })
        }
        #expect(cancel.requests.allSatisfy { $0.header("Idempotency-Key") == nil }, "Cancelar una invitación no la lleva")
    }

    @Test func anInvitationIsReadAndAcceptedWithItsToken() async throws {
        let preview = RecordingAPI(responding: try sample("FamilyInvitation.full"))
        #expect(try await FamilyFeature.liveRepository(api: preview.client).invitation(token: "tok_1") != nil)
        #expect(preview.requests.first?.operationName == "FamilyInvitation")
        #expect(preview.requests.first?.query == (try Operations.familyInvitation.document()))
        #expect(preview.requests.first?.variables == ["token": .string("tok_1")])

        let accept = RecordingAPI(responding: try sample("AcceptFamilyInvitation.InvitationExpired.full"))
        #expect(try await FamilyFeature.liveRepository(api: accept.client).accept(token: "tok_1", idempotencyKey: key) == .expired("InvitationExpired.message"))
        #expect(accept.requests.first?.operationName == "AcceptFamilyInvitation")
        #expect(accept.requests.first?.query == (try Operations.acceptFamilyInvitation.document()))
        #expect(accept.requests.first?.variables == ["token": .string("tok_1")])
        #expect(accept.requests.first?.header("Idempotency-Key") == key.uuidString.lowercased())
    }

    @Test func validationErrorsGoToTheirField() async throws {
        let api = RecordingAPI(responding: validation([
            ("input.name", "Escribe el nombre."),
            ("input.role", "Elige adulto o hijo."),
            ("input.relationship", "Ese parentesco es solo de quien creó la familia."),
            ("input.birthDate", "La fecha de nacimiento es obligatoria para un hijo."),
            ("input.birthDate", "La fecha de nacimiento no es válida."),
        ]))
        let error = await #expect(throws: MemberRejected.self) {
            _ = try await FamilyFeature.liveRepository(api: api.client).add(NewMember(name: " ", role: .child, relationship: .founder, birthDate: nil), idempotencyKey: key)
        }
        #expect(error?.fields == [
            .name: "Escribe el nombre.",
            .role: "Elige adulto o hijo.",
            .relationship: "Ese parentesco es solo de quien creó la familia.",
            .birthDate: "La fecha de nacimiento es obligatoria para un hijo.",
        ])
        #expect(AppError(try #require(error)).code == "validation_failed")
    }

    @Test func aProblemWithThePersonIsTheWholePerson() async throws {
        let update = RecordingAPI(responding: validation([("input.personId", "Para cambiar tus datos usa tu perfil.")]))
        let edited = await #expect(throws: MemberRejected.self) {
            _ = try await FamilyFeature.liveRepository(api: update.client).update("p_1", changes: MemberChanges(name: "Yo"), idempotencyKey: key)
        }
        #expect(edited?.fields == [.person: "Para cambiar tus datos usa tu perfil."])

        let invite = RecordingAPI(responding: validation([("personId", "Solo se invita a un adulto; un hijo no tiene cuenta.")]))
        let invited = await #expect(throws: MemberRejected.self) {
            _ = try await FamilyFeature.liveRepository(api: invite.client).invite("p_3", idempotencyKey: key)
        }
        #expect(invited?.fields == [.person: "Solo se invita a un adulto; un hijo no tiene cuenta."])

        let remove = RecordingAPI(responding: validation([("personId", "Esa persona tiene cuenta: solo ella puede cambiar sus datos o salir de la familia.")]))
        let removed = await #expect(throws: MemberRejected.self) {
            _ = try await FamilyFeature.liveRepository(api: remove.client).remove("p_9", idempotencyKey: key)
        }
        #expect(removed?.fields[.person] != nil)
    }

    @Test func aFieldTheScreenDoesNotShowKeepsTheErrorAsItCame() async throws {
        let api = RecordingAPI(responding: validation([("input", "Algo raro.")]))
        let error = await #expect(throws: APIError.self) {
            _ = try await FamilyFeature.liveRepository(api: api.client).add(NewMember(name: "Ana", role: .adult, relationship: .spouse, birthDate: nil), idempotencyKey: key)
        }
        #expect(error?.code == "validation_failed")

        // Otro error no se toca.
        let other = RecordingAPI(responding: Data(#"{"errors":[{"message":"x","extensions":{"code":"feature_disabled"}}]}"#.utf8))
        let disabled = await #expect(throws: APIError.self) {
            _ = try await FamilyFeature.liveRepository(api: other.client).invite("p_2", idempotencyKey: key)
        }
        #expect(disabled?.code == "feature_disabled")
    }

    @Test func pathsAndFields() {
        #expect(GraphQLFamilyRepository.field("input.name") == .name)
        #expect(GraphQLFamilyRepository.field("input.role") == .role)
        #expect(GraphQLFamilyRepository.field("input.relationship") == .relationship)
        #expect(GraphQLFamilyRepository.field("input.birthDate") == .birthDate)
        #expect(GraphQLFamilyRepository.field("input.personId") == .person)
        #expect(GraphQLFamilyRepository.field("personId") == .person)
        #expect(GraphQLFamilyRepository.field("token") == nil)
    }
}
