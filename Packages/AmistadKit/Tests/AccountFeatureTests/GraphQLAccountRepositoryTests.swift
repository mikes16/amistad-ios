import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
private func sample(_ name: String) throws -> Data {
    try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
}

@Suite("Cuenta: repositorio real")
struct GraphQLAccountRepositoryTests {
    @Test func meHasNoVariables() async throws {
        let api = RecordingAPI(responding: try sample("Me.full"))
        let repository = AccountFeature.liveRepository(api: api.client)

        let me = try await repository.me()

        #expect(api.requests.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "Me")
        #expect(request.query == (try Operations.me.document()))
        #expect(request.variables == [:])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(me.personId == "me_1")
        #expect(me.name == "Me.name")
        #expect(me.email == "Me.email")
        #expect(me.birthDate == CalendarDay(year: 2026, month: 12, day: 13))
    }

    @Test func updateMeSendsOnlyWhatChanges() async throws {
        let api = RecordingAPI(responding: try sample("UpdateMe.full"))
        let repository = AccountFeature.liveRepository(api: api.client)

        let me = try await repository.updateMe(ProfileChanges(
            name: "Ana Torres",
            phone: .set("8441234567"),
            birthDate: .set(CalendarDay(year: 1990, month: 5, day: 4))
        ))
        _ = try await repository.updateMe(ProfileChanges(phone: .clear, birthDate: .clear))
        _ = try await repository.updateMe(ProfileChanges(name: "Ana"))

        let requests = api.requests
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.operationName == "UpdateMe" })
        #expect(requests[0].query == (try Operations.updateMe.document()))
        #expect(requests.allSatisfy { $0.header("Idempotency-Key") == nil })
        #expect(requests[0].variables == ["input": .object([
            "name": .string("Ana Torres"),
            "phone": .string("8441234567"),
            "birthDate": .string("1990-05-04"),
        ])], "Sin idioma: el de la cuenta se queda como está en la API")
        // `null` borra; lo que no va no cambia.
        #expect(requests[1].variables == ["input": .object(["phone": .null, "birthDate": .null])])
        #expect(requests[2].variables == ["input": .object(["name": .string("Ana")])])
        #expect(me.name == "Me.name")
    }

    @Test func deleteMeWithoutAppleHasNoVariables() async throws {
        let blocked = RecordingAPI(responding: try sample("DeleteMe.HasActiveRegistrations.full"))
        #expect(try await AccountFeature.liveRepository(api: blocked.client).deleteMe(appleAuthorizationCode: nil) == .blocked(registrations: 1, waitlistEntries: 1))

        let deleted = RecordingAPI(responding: try sample("DeleteMe.AccountDeleted.full"))
        #expect(try await AccountFeature.liveRepository(api: deleted.client).deleteMe(appleAuthorizationCode: nil) == .deleted)

        let request = try #require(deleted.requests.first)
        #expect(deleted.requests.count == 1)
        #expect(request.operationName == "DeleteMe")
        #expect(request.query == (try Operations.deleteMe.document()))
        #expect(request.variables == [:], "Una cuenta solo de Google no manda nada de Apple")
        #expect(request.header("Idempotency-Key") == nil)
    }

    @Test func deleteMeSendsTheAppleCodeOnceInThatRequest() async throws {
        let api = RecordingAPI(responding: try sample("DeleteMe.AccountDeleted.full"))
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(try await repository.deleteMe(appleAuthorizationCode: AppleAuthorizationCode("c0de.de.apple")) == .deleted)

        let request = try #require(api.requests.first)
        #expect(api.requests.count == 1)
        #expect(request.variables == ["appleAuthorizationCode": .string("c0de.de.apple")])
        #expect(request.header("Idempotency-Key") == nil)
        #expect(!"\(AppleAuthorizationCode("c0de.de.apple"))".contains("c0de"), "Al describirlo no muestra el código")
    }

    @Test func theDeletionCheckAsksWithoutVariables() async throws {
        let api = RecordingAPI(responding: try sample("AccountDeletionCheck.full"))

        let check = try await AccountFeature.liveRepository(api: api.client).deletionCheck()

        let request = try #require(api.requests.first)
        #expect(request.operationName == "AccountDeletionCheck")
        #expect(request.query == (try Operations.accountDeletionCheck.document()))
        #expect(request.variables == [:])
        #expect(check.personId == "me_1")
    }
}
