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
    @Test func operationShipsWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.me.bundle) == ["Me"])
        #expect(try Operations.me.document().hasPrefix("query Me {"))
    }

    @Test func responsesMap() throws {
        let full = try response("Me.full", as: MeResponse.self).me.toDomain()
        #expect(full.email != nil)
        #expect(full.hasStaffAccess)

        let minimal = try response("Me.minimal", as: MeResponse.self).me.toDomain()
        #expect(minimal.email == nil)
        #expect(minimal.phone == nil)
    }
}

@MainActor
@Suite("Cuenta: Más")
struct MoreViewModelTests {
    @Test func withSessionLoadsMyAccount() async {
        let repository = FakeAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = MoreViewModel(repository: repository, session: session, version: "1.2.3", legalTexts: { RemoteConfig.sample.texts })
        #expect(model.account == nil)

        await model.load()

        #expect(model.account?.title == "Ana Lucía Torres")
        #expect(model.account?.subtitle == "ana@example.org")
        #expect(model.legal?.privacyURL?.absoluteString == "https://somosamistad.org/privacidad")
        #expect(model.version == "1.2.3")

        await model.signOut()
        #expect(session.signOutCount == 1)
        #expect(!model.isSignedIn)
        await model.load()
        #expect(model.account == nil)
        #expect(await repository.requests == 1)
    }

    @Test func withoutSessionOrConfig() async {
        let repository = FakeAccountRepository()
        let model = MoreViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: false),
            version: "1.2.3",
            legalTexts: { nil }
        )
        await model.load()
        #expect(model.account == nil)
        #expect(model.legal == nil)
        #expect(await repository.requests == 0)
    }

    @Test func aFailedLoadHidesTheRow() async {
        let model = MoreViewModel(
            repository: FakeAccountRepository(failing: true),
            session: FakeAccountSession(isSignedIn: true),
            version: "1.2.3",
            legalTexts: { nil }
        )
        await model.load()
        #expect(model.account == nil)
    }

    @Test func nameless() async {
        let me = Me(personId: "p", name: "", email: nil, phone: "8440000000", language: "es", hasStaffAccess: false, hasPanelAccess: false)
        let model = MoreViewModel(
            repository: FakeAccountRepository(me: me),
            session: FakeAccountSession(isSignedIn: true),
            version: "1.2.3",
            legalTexts: { nil }
        )
        await model.load()
        #expect(model.account == AccountSummary(me))
        #expect(model.account?.title == "Mi cuenta")
        #expect(model.account?.subtitle == "8440000000")
        #expect(model.account?.avatarName == "A")
    }
}

@MainActor
@Suite("Cuenta: entrar")
struct SignInViewModelTests {
    @Test func signsInWithTheTrimmedToken() async {
        let session = FakeAccountSession(isSignedIn: false)
        let model = SignInViewModel(session: session, allowsDevToken: true)
        #expect(!model.canSubmit)

        model.token = "  dev:1234 \n"
        #expect(model.canSubmit)
        await model.submit()

        #expect(session.signedInTokens == ["dev:1234"])
        #expect(session.isSignedIn)
    }
}

@MainActor
@Suite("Cuenta: bienvenida de Servidores")
struct StaffWelcomeViewModelTests {
    @Test func showsAccessAndOffersNotifications() async {
        let permissions = FixedNotificationPermissions(.notDetermined)
        let model = StaffWelcomeViewModel(
            repository: FakeAccountRepository(),
            session: FakeAccountSession(isSignedIn: true),
            permissions: permissions,
            now: { Sample.now }
        )
        #expect(model.greeting == "Hola")
        #expect(model.today == Fmt.longDay(Sample.now))

        await model.load()

        #expect(model.greeting == "Hola, Ana")
        #expect(model.access == .active)
        #expect(model.offersNotifications)

        await model.requestNotifications()
        #expect(permissions.requestCount == 1)
        #expect(!model.offersNotifications)
    }

    @Test func aPermissionTheAppDoesNotKnowIsNotOffered() async {
        let model = StaffWelcomeViewModel(
            repository: FakeAccountRepository(),
            session: FakeAccountSession(isSignedIn: true),
            permissions: FixedNotificationPermissions(.unknown),
            now: { Sample.now }
        )
        await model.load()
        #expect(!model.offersNotifications)
    }

    @Test func withoutAccessOrWithError() async {
        let me = Me(personId: "p", name: "Luis", email: nil, phone: nil, language: "es", hasStaffAccess: false, hasPanelAccess: false)
        let missing = StaffWelcomeViewModel(
            repository: FakeAccountRepository(me: me),
            session: FakeAccountSession(isSignedIn: true),
            permissions: FixedNotificationPermissions(.authorized)
        )
        await missing.load()
        #expect(missing.access == .missing)
        #expect(missing.access?.message == "Todavía no tienes acceso a ningún evento. Pídelo a tu coordinador.")
        #expect(!missing.offersNotifications)

        let failing = StaffWelcomeViewModel(
            repository: FakeAccountRepository(failing: true),
            session: FakeAccountSession(isSignedIn: true),
            permissions: FixedNotificationPermissions(.authorized)
        )
        await failing.load()
        #expect(failing.state == .failed(AppError(.offline)))
        #expect(failing.access == nil)
    }

    @Test func withoutSessionDoesNotAsk() async {
        let repository = FakeAccountRepository()
        let model = StaffWelcomeViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: false),
            permissions: FixedNotificationPermissions(.authorized)
        )
        await model.load()
        #expect(model.state == .loading)
        #expect(await repository.requests == 0)
    }
}
