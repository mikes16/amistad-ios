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
    }
}
