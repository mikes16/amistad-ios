import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

@MainActor
@Suite("Cuenta: la sesión")
struct UserSessionTests {
    /// La sesión con su servicio y su registro del teléfono. La sesión no retiene el registro (la app sí):
    /// lo retiene esto.
    private struct Fixture {
        let session: UserSession
        let authenticator: FakeAuthenticator
        let log: EventLog
        let device: RecordingDevice
    }

    private func makeSession(token: String? = nil) -> Fixture {
        let log = EventLog()
        let authenticator = FakeAuthenticator(log: log, token: token)
        let session = UserSession(authenticator: authenticator)
        let device = RecordingDevice(log: log)
        device.session = session
        session.attach(device: device)
        return Fixture(session: session, authenticator: authenticator, log: log, device: device)
    }

    @Test func restoresTheSavedSession() {
        #expect(makeSession(token: "guardado").session.isSignedIn)
        #expect(!makeSession().session.isSignedIn)
    }

    @Test func appleSignsInThenRegistersThePhone() async throws {
        let fixture = makeSession()
        let session = fixture.session
        let log = fixture.log
        try await session.signInWithApple(identityToken: "id-token", nonce: "crudo", fullName: "  Ana Torres ")

        #expect(session.isSignedIn)
        #expect(log.events == ["auth.apple(id-token, crudo)", "device.sync(signedIn: true)"])
        #expect(session.suggestedName == "  Ana Torres ")
        #expect(session.notice == nil)
    }

    @Test func appleWithoutNameSuggestsNothing() async throws {
        let fixture = makeSession()
        let session = fixture.session
        try await session.signInWithApple(identityToken: "id-token", nonce: "crudo", fullName: "   ")
        #expect(session.suggestedName == nil)
    }

    @Test func googleSignsInThenRegistersThePhone() async throws {
        let fixture = makeSession()
        let session = fixture.session
        let log = fixture.log
        try await session.signInWithGoogle()

        #expect(session.isSignedIn)
        #expect(log.events == ["auth.google", "device.sync(signedIn: true)"])
        #expect(await session.accessToken() == "token-1")
    }

    @Test func devTokenSignsIn() async {
        let fixture = makeSession()
        let session = fixture.session
        let log = fixture.log
        await session.signIn(devToken: "dev:1234")

        #expect(session.isSignedIn)
        #expect(log.events == ["auth.dev(dev:1234)", "device.sync(signedIn: true)"])
        #expect(await session.accessToken() == "dev:1234")
    }

    @Test(arguments: [SignInError.cancelled, .offline, .failed])
    func aFailedSignInLeavesNoSession(_ error: SignInError) async {
        let fixture = makeSession()
        let session = fixture.session
        let authenticator = fixture.authenticator
        let log = fixture.log
        authenticator.failSignIn(with: error)

        await #expect(throws: error) { try await session.signInWithGoogle() }
        await #expect(throws: error) { try await session.signInWithApple(identityToken: "t", nonce: "n", fullName: nil) }

        #expect(!session.isSignedIn)
        #expect(log.count("device.sync(signedIn: true)") == 0)
    }

    @Test func signOutUnregistersThePhoneFirst() async throws {
        let fixture = makeSession()
        let session = fixture.session
        let log = fixture.log
        try await session.signInWithGoogle()

        await session.signOut()

        #expect(!session.isSignedIn)
        #expect(log.events == [
            "auth.google",
            "device.sync(signedIn: true)",
            "device.unregister(signedIn: true)",
            "auth.signOut",
        ])
        #expect(session.notice == nil)
        #expect(await session.accessToken() == nil)
    }

    @Test func signOutWithoutSessionDoesNothing() async {
        let fixture = makeSession()
        let session = fixture.session
        let log = fixture.log
        await session.signOut()
        #expect(log.events.isEmpty)
    }

    @Test func anUnavailableTokenKeepsTheSession() async {
        let fixture = makeSession(token: "guardado")
        let session = fixture.session
        let authenticator = fixture.authenticator
        let log = fixture.log
        authenticator.answerTokens(with: .unavailable)

        #expect(await session.accessToken() == nil)
        #expect(session.isSignedIn)
        #expect(session.notice == nil)
        #expect(log.count("auth.signOut") == 0)
    }

    @Test func aSessionTheServiceNoLongerRenewsExpiresOnce() async {
        let fixture = makeSession(token: "guardado")
        let session = fixture.session
        let authenticator = fixture.authenticator
        let log = fixture.log
        authenticator.answerTokens(with: .signedOut)

        async let first = session.accessToken()
        async let second = session.accessToken()
        #expect(await [first, second] == [nil, nil])

        #expect(!session.isSignedIn)
        #expect(session.notice == .expired)
        #expect(log.count("auth.signOut") == 1)
        // El teléfono no se da de baja: el token ya no sirve para eso.
        #expect(log.events.filter { $0.hasPrefix("device.") }.isEmpty)

        session.dismissNotice()
        #expect(session.notice == nil)
    }

    @Test func aRejectedCurrentTokenExpiresTheSessionOnce() async {
        let fixture = makeSession(token: "vigente")
        let session = fixture.session
        let log = fixture.log

        await session.tokenRejected("vigente")
        await session.tokenRejected("vigente")

        #expect(!session.isSignedIn)
        #expect(session.notice == .expired)
        #expect(log.count("auth.signOut") == 1)
    }

    @Test func aRejectedOldTokenIsIgnored() async {
        let fixture = makeSession(token: "nuevo")
        let session = fixture.session
        let log = fixture.log

        await session.tokenRejected("viejo")

        #expect(session.isSignedIn)
        #expect(session.notice == nil)
        #expect(log.count("auth.signOut") == 0)
    }

    @Test func signingInAgainClearsTheNotice() async throws {
        let fixture = makeSession(token: "vigente")
        let session = fixture.session
        await session.tokenRejected("vigente")
        #expect(session.notice == .expired)

        try await session.signInWithGoogle()

        #expect(session.isSignedIn)
        #expect(session.notice == nil)
    }

    @Test func afterDeletionTheSessionEndsWithoutUnregistering() async throws {
        let fixture = makeSession()
        let session = fixture.session
        let log = fixture.log
        try await session.signInWithGoogle()

        await session.endAfterDeletion()

        #expect(!session.isSignedIn)
        #expect(session.notice == .accountDeleted)
        #expect(log.events == ["auth.google", "device.sync(signedIn: true)", "auth.signOut"])
    }

    /// De punta a punta: la API contesta `unauthenticated` a una llamada con el token vigente.
    @Test func theAPIRejectingTheTokenEndsTheSessionWithoutRetrying() async throws {
        let fixture = makeSession(token: "vigente")
        let session = fixture.session
        let log = fixture.log
        let api = RecordingAPI(
            responding: Data(#"{"errors":[{"message":"Inicia sesión.","extensions":{"code":"unauthenticated"}}]}"#.utf8),
            tokenProvider: AccountFeature.tokenProvider(for: session)
        )
        let repository = AccountFeature.liveRepository(api: api.client)

        await #expect(throws: (any Error).self) { try await repository.me() }

        #expect(api.requests.count == 1)
        #expect(api.requests.first?.header("Authorization") == "Bearer vigente")
        #expect(!session.isSignedIn)
        #expect(session.notice == .expired)
        #expect(log.count("auth.signOut") == 1)

        // Sin sesión, la siguiente llamada sale sin token y no vuelve a avisar.
        await #expect(throws: (any Error).self) { try await repository.me() }
        #expect(api.requests.count == 2)
        #expect(api.requests.last?.header("Authorization") == nil)
        #expect(log.count("auth.signOut") == 1)
    }
}
