import AmistadCore
import Foundation
import Testing
@testable import AccountFeature
@testable import AmistadAPI

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

@Suite("Cuenta: operaciones y mapeo")
struct AccountMappingTests {
    @Test func operationsShipWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.me.bundle) == ["DeleteMe", "Me", "ServiceStatus", "UpdateMe"])
        #expect(try Operations.me.document().hasPrefix("query Me {"))
        #expect(try Operations.updateMe.document().hasPrefix("mutation UpdateMe($input: UpdateMeInput!) {"))
        #expect(try Operations.deleteMe.document().hasPrefix("mutation DeleteMe {"))
        // El idioma del perfil se queda en la API (la app es en español) y los accesos no se usan: no se piden.
        for field in ["language", "hasStaffAccess", "hasPanelAccess"] {
            #expect(try !Operations.me.document().contains(field))
            #expect(try !Operations.updateMe.document().contains(field))
        }
    }

    @Test(arguments: ["Me", "UpdateMe"])
    func meMaps(_ operation: String) throws {
        func me(_ variant: String) throws -> Me {
            if operation == "Me" {
                return try response("Me.\(variant)", as: MeResponse.self).me.toDomain()
            }
            return try response("UpdateMe.\(variant)", as: UpdateMeResponse.self).updateMe.toDomain()
        }
        let full = try me("full")
        #expect(full.personId == "me_1")
        #expect(full.name == "Me.name")
        #expect(full.email == "Me.email")
        #expect(full.phone == "Me.phone")
        #expect(full.birthDate == CalendarDay(year: 2026, month: 12, day: 13))

        let minimal = try me("minimal")
        #expect(minimal.email == nil)
        #expect(minimal.phone == nil)
        #expect(minimal.birthDate == nil)
    }

    @Test func aNamelessAccountNeedsItsProfile() throws {
        let json = #"{"data":{"me":{"personId":"p","name":"","email":null,"phone":null,"birthDate":null}}}"#
        let me = try GraphQLClient.decode(MeResponse.self, from: Data(json.utf8), status: 200).me.toDomain()
        #expect(me.needsProfile)
    }

    @Test(arguments: ["full", "minimal"])
    func deletionMaps(_ variant: String) throws {
        let deleted = try response("DeleteMe.AccountDeleted.\(variant)", as: DeleteMeResponse.self).deleteMe
        #expect(try deleted.toDomain() == .deleted)

        let blocked = try response("DeleteMe.HasActiveRegistrations.\(variant)", as: DeleteMeResponse.self).deleteMe
        #expect(try blocked.toDomain() == .blocked(registrations: 1, waitlistEntries: 1))
    }

    @Test func anUnknownDeletionResultIsAnError() throws {
        let json = #"{"data":{"deleteMe":{"__typename":"SomethingNew"}}}"#
        let result = try GraphQLClient.decode(DeleteMeResponse.self, from: Data(json.utf8), status: 200).deleteMe
        #expect(throws: APIError.self) { try result.toDomain() }
    }
}

@MainActor
@Suite("Cuenta: Más")
struct MoreViewModelTests {
    private func makeModel(
        _ repository: FakeAccountRepository = FakeAccountRepository(),
        session: FakeAccountSession = FakeAccountSession(isSignedIn: true),
        legalTexts: LegalTexts? = RemoteConfig.sample.texts
    ) -> MoreViewModel {
        MoreViewModel(repository: repository, session: session, version: "1.2.3", legalTexts: { legalTexts })
    }

    @Test func withSessionLoadsMyAccount() async {
        let repository = FakeAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = makeModel(repository, session: session)
        #expect(model.account?.title == "Mi cuenta")

        await model.load()

        #expect(model.account?.title == "Ana Lucía Torres")
        #expect(model.account?.subtitle == "ana@example.org")
        #expect(model.legal?.privacyURL?.absoluteString == "https://somosamistad.org/privacidad")
        #expect(model.version == "1.2.3")

        await session.signOut()
        #expect(!model.isSignedIn)
        #expect(model.account == nil)
        await model.load()
        #expect(model.account == nil)
        #expect(await repository.requests == 1)
    }

    @Test func withoutSessionOrConfig() async {
        let repository = FakeAccountRepository()
        let model = makeModel(repository, session: FakeAccountSession(isSignedIn: false), legalTexts: nil)
        await model.load()
        #expect(model.account == nil)
        #expect(model.legal == nil)
        #expect(await repository.requests == 0)
    }

    /// «Mis eventos» y «Mis boletos» son filas fijas con sesión: también sin red, y aunque Inicio no haya cargado.
    @Test func myEventsAndTicketsAreAlwaysThereWithASession() async {
        let session = FakeAccountSession(isSignedIn: true)
        let model = makeModel(FakeAccountRepository(failing: true), session: session)
        #expect(model.showsMyRegistrations)
        await model.load()
        #expect(model.showsMyRegistrations, "Aunque no haya cargado mi cuenta")
        await session.signOut()
        #expect(!model.showsMyRegistrations)
    }

    @Test func aFailedLoadStillLeadsToMyAccount() async {
        let model = makeModel(FakeAccountRepository(failing: true))
        await model.load()
        #expect(model.account?.title == "Mi cuenta")
        #expect(model.account?.subtitle == nil)
    }

    @Test func nameless() async {
        let me = Me(personId: "p", name: "", email: nil, phone: "8440000000")
        let model = makeModel(FakeAccountRepository(me: me))
        await model.load()
        #expect(model.account == AccountSummary(me))
        #expect(model.account?.title == "Mi cuenta")
        #expect(model.account?.subtitle == "8440000000")
        #expect(model.account?.avatarName == "A")
    }
}

@MainActor
@Suite("Cuenta: lo pendiente en otra pantalla")
struct PendingReviewTests {
    @Test func myAccountLeadsToWhatIsPendingOnlyWithASession() async {
        let session = FakeAccountSession(isSignedIn: true)
        let model = AccountViewModel(repository: FakeAccountRepository(), session: session, pendingReviews: {
            [PendingReview(id: "ev_1", label: "Revisar el cobro sin confirmar · Retiro")]
        })
        #expect(model.pendingReviews.map(\.id) == ["ev_1"])
        await session.signOut()
        #expect(model.pendingReviews.isEmpty)
    }
}
