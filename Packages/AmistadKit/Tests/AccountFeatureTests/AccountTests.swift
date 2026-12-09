import AmistadCore
import AmistadTestSupport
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
        #expect(GraphQLDocuments.names(in: Operations.me.bundle) == ["AccountDeletionCheck", "DeleteMe", "Me", "ServiceStatus", "UpdateMe"])
        #expect(try Operations.me.document().hasPrefix("query Me {"))
        #expect(try Operations.updateMe.document().hasPrefix("mutation UpdateMe($input: UpdateMeInput!) {"))
        #expect(try Operations.deleteMe.document().hasPrefix("mutation DeleteMe($appleAuthorizationCode: String) {"))
        #expect(try Operations.accountDeletionCheck.document().hasPrefix("query AccountDeletionCheck {"))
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

    @Test(arguments: ["full", "minimal"])
    func theDeletionCheckMaps(_ variant: String) throws {
        let check = try response("AccountDeletionCheck.\(variant)", as: AccountDeletionCheckResponse.self).toDomain()
        #expect(check.personId == "me_1")
        #expect(check.registrations.map(\.id) == ["registration_1"])
        // `RegistrationStatus.cancelled` (el primero del schema) no ocupa lugar.
        #expect(check.registrations.first?.holdsPlaces == false)
        #expect(check.blockingRegistrations == 0)
        if variant == "full" {
            #expect(check.othersHaveAccount == [true], "Un miembro, con cuenta, que no soy yo")
            #expect(check.registrations.first?.peopleWithPlace == ["registrationattendee_1"])
        } else {
            #expect(check.othersHaveAccount.isEmpty, "Sin familia")
            #expect(check.registrations.first?.peopleWithPlace.isEmpty == true, "Sin `personId`")
        }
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
        MoreViewModel(repository: repository, session: session, version: "1.2.3", legal: {
            LegalLinks.resolve(server: legalTexts, app: .app(privacy: nil, terms: nil, site: URL(string: "https://somosamistad.org")!))
        })
    }

    @Test func withSessionLoadsMyAccount() async {
        let repository = FakeAccountRepository()
        let session = FakeAccountSession(isSignedIn: true)
        let model = makeModel(repository, session: session)
        #expect(model.account?.title == "Mi cuenta")

        await model.load()

        #expect(model.account?.title == "Ana Lucía Torres")
        #expect(model.account?.subtitle == "ana@example.org")
        #expect(model.legal.privacyURL?.absoluteString == "https://somosamistad.org/privacidad")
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
        #expect(model.legal.privacyURL?.absoluteString == "https://somosamistad.org/privacidad", "Sin configuración, el de la app")
        #expect(model.legal.termsURL == nil)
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

/// El aviso de privacidad se ve siempre en las dos apps: el del servidor si lo manda, si no el de la app.
@MainActor
@Suite("Cuenta: aviso de privacidad y términos")
struct LegalLinksTests {
    private let site = URL(string: "https://somosamistad.org")!

    @Test func theAppHasItsOwnFromItsBuildKeys() {
        let fallback = LegalLinks.app(privacy: nil, terms: "", site: site)
        #expect(fallback.privacyURL == URL(string: "https://somosamistad.org/privacidad"))
        #expect(fallback.termsURL == nil, "Sin llave de términos, no se pintan")
        let configured = LegalLinks.app(privacy: "https://ejemplo.org/aviso", terms: "https://ejemplo.org/terminos", site: site)
        #expect(configured.privacyURL == URL(string: "https://ejemplo.org/aviso"))
        #expect(configured.termsURL == URL(string: "https://ejemplo.org/terminos"))
        #expect(LegalLinks.app(privacy: "javascript:alert(1)", terms: "ftp://x.org", site: site)
            == LegalLinks(privacyURL: URL(string: "https://somosamistad.org/privacidad"), termsURL: nil))
    }

    @Test func whatTheServerSendsWinsAndWhatItDoesNotKeepsTheAppOnes() {
        let app = LegalLinks.app(privacy: nil, terms: "https://somosamistad.org/terminos", site: site)
        let server = LegalLinks.resolve(server: LegalTexts(privacyUrl: "https://panel.org/privacidad", termsUrl: nil), app: app)
        #expect(server.privacyURL == URL(string: "https://panel.org/privacidad"))
        #expect(server.termsURL == URL(string: "https://somosamistad.org/terminos"))
        #expect(LegalLinks.resolve(server: nil, app: app) == app)
        #expect(LegalLinks.resolve(server: LegalTexts(privacyUrl: "no es una dirección", termsUrl: nil), app: app) == app)
    }

    /// Los bordes: los términos del servidor también ganan, `https:` sin servidor (un `//` crudo en el `.xcconfig`) o
    /// una llave de ejemplo sin llenar no son dirección, los espacios se quitan, y vacío es vacío.
    @Test func theEdgesOfTheLegalLinks() {
        let app = LegalLinks.app(privacy: nil, terms: "https://somosamistad.org/terminos", site: site)
        let server = LegalLinks.resolve(server: LegalTexts(privacyUrl: nil, termsUrl: "https://panel.org/terminos"), app: app)
        #expect(server.termsURL == URL(string: "https://panel.org/terminos"), "Los términos del servidor ganan")
        #expect(server.privacyURL == URL(string: "https://somosamistad.org/privacidad"))
        for broken in ["https:", "https://", "https://<proyecto>.org/aviso", "<dirección>"] {
            #expect(LegalLinks.app(privacy: broken, terms: broken, site: site)
                == LegalLinks(privacyURL: URL(string: "https://somosamistad.org/privacidad"), termsURL: nil), "\(broken)")
        }
        #expect(LegalLinks.app(privacy: "  https://ejemplo.org/aviso \n", terms: nil, site: site).privacyURL == URL(string: "https://ejemplo.org/aviso"))
        #expect(LegalLinks.none.isEmpty)
        #expect(!LegalLinks(privacyURL: nil, termsURL: URL(string: "https://ejemplo.org")).isEmpty)
        #expect(!LegalLinks(privacyURL: URL(string: "https://ejemplo.org"), termsURL: nil).isEmpty)
    }

    @Test func signInAndMyAccountShowWhatTheyAreGiven() async {
        let links = LegalLinks.app(privacy: nil, terms: nil, site: site)
        let signIn = SignInViewModel(session: FakeAccountSession(isSignedIn: false), nonces: FixedAppleNonces(), allowsDevToken: false, legal: { links })
        #expect(signIn.legal == links)
        let account = AccountViewModel(repository: FakeAccountRepository(), session: FakeAccountSession(isSignedIn: true), legal: { links })
        #expect(account.legal == links)
        #expect(AccountViewModel(repository: FakeAccountRepository(), session: FakeAccountSession(isSignedIn: true)).legal.isEmpty,
                "Amistad lo muestra en «Más», no en «Mi cuenta»")
    }
}
