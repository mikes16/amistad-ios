import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// La sesión con su servicio y su registro del teléfono. La sesión no retiene el registro (la app sí): lo
/// retiene esto.
@MainActor
struct SessionFixture {
    let session: UserSession
    let authenticator: FakeAuthenticator
    let log: EventLog
    let device: RecordingDevice

    /// - Parameter clock: el reloj de la sesión; sin él, el de verdad.
    init(
        token: String? = nil,
        timeout: Duration = .seconds(8),
        clock: ManualClock? = nil,
        tokenGate: Gate<AccessTokenState>? = nil,
        refreshGate: Gate<RefreshResult>? = nil,
        signOutGate: Gate<Void>? = nil,
        signInGate: Gate<Void>? = nil
    ) {
        log = EventLog()
        authenticator = FakeAuthenticator(
            log: log,
            token: token,
            tokenGate: tokenGate,
            refreshGate: refreshGate,
            signOutGate: signOutGate,
            signInGate: signInGate
        )
        if let clock {
            session = UserSession(authenticator: authenticator, timeout: timeout, now: { clock.now })
        } else {
            session = UserSession(authenticator: authenticator, timeout: timeout)
        }
        device = RecordingDevice(log: log)
        device.session = session
        session.attach(device: device)
    }

    /// Un cliente de la API que pide el token a esta sesión y contesta con `respond`.
    func api(_ respond: @escaping @Sendable (RecordedRequest) -> Data) -> RecordingAPI {
        RecordingAPI(tokenProvider: AccountFeature.tokenProvider(for: session), respond: respond)
    }
}

/// El token de la sesión, pero la llamada se detiene ya con él, como si fuera en camino, hasta que la prueba
/// la suelta (sin detener ningún hilo).
private struct HeldTokens: AccessTokenProviding {
    let session: any AccessTokenProviding
    let held: Gate<Void>

    func accessToken() async -> AccessToken {
        let token = await session.accessToken()
        try? await held.wait()
        return token
    }

    func tokenRejected(_ token: String) async -> TokenRejection {
        await session.tokenRejected(token)
    }
}

/// Por qué falló una llamada, como la ve la app.
@MainActor
private func reason(of work: () async throws -> some Any) async -> AppError.Reason? {
    do {
        _ = try await work()
        return nil
    } catch {
        return AppError(error).reason
    }
}

@MainActor
@Suite("Cuenta: la sesión")
struct UserSessionTests {
    // MARK: - Entrar y salir

    @Test func restoresTheSavedSession() {
        #expect(SessionFixture(token: "guardado").session.isSignedIn)
        #expect(!SessionFixture().session.isSignedIn)
    }

    @Test func appleSignsInThenRegistersThePhone() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        try await session.signInWithApple(identityToken: "id-token", nonce: "crudo", fullName: "  Ana Torres ")

        #expect(session.isSignedIn)
        #expect(session.suggestedName == "  Ana Torres ")
        #expect(session.notice == nil)
        await eventually { fixture.log.events == ["auth.apple(id-token, crudo)", "device.sync(signedIn: true)"] }
    }

    @Test func appleWithoutNameSuggestsNothing() async throws {
        let session = SessionFixture().session
        try await session.signInWithApple(identityToken: "id-token", nonce: "crudo", fullName: "   ")
        #expect(session.suggestedName == nil)
    }

    @Test func googleSignsIn() async throws {
        let fixture = SessionFixture()
        try await fixture.session.signInWithGoogle()

        #expect(fixture.session.isSignedIn)
        #expect(await fixture.session.credential() == .token("token-1"))
        await eventually { fixture.log.count("device.sync(signedIn: true)") == 1 }
    }

    @Test func devTokenSignsIn() async throws {
        let fixture = SessionFixture()
        try await fixture.session.signIn(devToken: "dev:1234")

        #expect(fixture.session.isSignedIn)
        #expect(await fixture.session.credential() == .token("dev:1234"))
    }

    /// F2: sin permiso, un token de desarrollo no abre sesión.
    @Test func aDevTokenThatIsNotAllowedFailsAndOpensNothing() async throws {
        let fixture = SessionFixture()
        fixture.authenticator.allowDevTokens(false)

        await #expect(throws: SignInError.notConfigured) { try await fixture.session.signIn(devToken: "dev:1234") }

        #expect(!fixture.session.isSignedIn)
        #expect(fixture.session.generation == 0)
        #expect(await fixture.session.credential() == .signedOut)
        #expect(fixture.log.count("device.sync(signedIn: true)") == 0)
    }

    @Test(arguments: [SignInError.cancelled, .offline, .failed])
    func aFailedSignInLeavesNoSession(_ error: SignInError) async {
        let fixture = SessionFixture()
        let session = fixture.session
        fixture.authenticator.failSignIn(with: error)

        await #expect(throws: error) { try await session.signInWithGoogle() }
        await #expect(throws: error) { try await session.signInWithApple(identityToken: "t", nonce: "n", fullName: nil) }

        #expect(!session.isSignedIn)
        #expect(session.generation == 0)
        #expect(fixture.log.count("device.sync(signedIn: true)") == 0)
    }

    @Test func everySignInAndSignOutChangesTheGeneration() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        let start = session.generation

        try await session.signInWithGoogle()
        let signedIn = session.generation
        await session.signOut()
        let signedOut = session.generation
        try await session.signInWithGoogle()

        #expect(start < signedIn)
        #expect(signedIn < signedOut)
        #expect(signedOut < session.generation)
    }

    /// E1: registrar el teléfono no retrasa el fin del inicio de sesión, y la baja sigue yendo después.
    @Test func registeringThePhoneDoesNotDelaySignIn() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        let registered = Gate<Void>()
        fixture.device.syncWork = { try? await registered.wait() }

        try await session.signInWithGoogle()
        #expect(session.isSignedIn)
        await registered.requested()

        let signingOut = Task { await session.signOut() }
        await eventually { session.isSigningOut }
        // La baja espera a que termine el registro.
        #expect(fixture.log.count("device.unregister(signedIn: true)") == 0)

        await registered.answer(())
        await signingOut.value

        #expect(fixture.log.events == [
            "auth.google",
            "device.sync(signedIn: true)",
            "device.unregister(signedIn: true)",
            "device.unregistered",
            "auth.signOut",
        ])
    }

    @Test func signOutUnregistersThePhoneFirst() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        try await session.signInWithGoogle()

        await session.signOut()

        #expect(!session.isSignedIn)
        #expect(!session.isSigningOut)
        #expect(fixture.log.events == [
            "auth.google",
            "device.sync(signedIn: true)",
            "device.unregister(signedIn: true)",
            "device.unregistered",
            "auth.signOut",
        ])
        #expect(session.notice == nil)
        #expect(await session.credential() == .signedOut)
    }

    @Test func signOutWithoutSessionDoesNothing() async {
        let fixture = SessionFixture()
        await fixture.session.signOut()
        #expect(fixture.log.events.isEmpty)
    }

    @Test func afterDeletionTheSessionEndsWithoutUnregistering() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        try await session.signInWithGoogle()
        await eventually { fixture.log.count("device.sync(signedIn: true)") == 1 }

        await session.endAfterDeletion()

        #expect(!session.isSignedIn)
        #expect(session.notice == .accountDeleted)
        #expect(fixture.log.events == ["auth.google", "device.sync(signedIn: true)", "auth.signOut"])
    }

    @Test func deletedWithoutAppleTheNoticeSaysHowToRemoveTheAccess() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        try await session.signInWithGoogle()

        await session.endAfterDeletion(appleAccessRemains: true)

        #expect(!session.isSignedIn)
        #expect(session.notice == .accountDeletedAppleAccessRemains)
        #expect(session.notice?.message.hasSuffix("ve a Ajustes → [tu nombre] → Inicio de sesión y seguridad → Iniciar sesión con Apple.") == true)
    }

    @Test func theAccountsIdentitiesAreAllItHasNotOnlyTheOneUsedNow() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        let both = AccountIdentities(providers: [.apple, .google], appleUserIds: ["apple.ana"])
        fixture.authenticator.link(both)
        #expect(session.identities == .none, "Sin sesión, ninguna")

        try await session.signInWithGoogle()
        #expect(session.identities == both, "Entró con Google, pero la cuenta también tiene Apple")

        await session.signOut()
        #expect(session.identities == .none)
    }

    // MARK: - F4: volver al frente

    @Test func returningToTheForegroundOpensASessionSavedMeanwhile() async {
        let fixture = SessionFixture()
        let session = fixture.session
        #expect(!session.isSignedIn)

        // Al arrancar no se pudo leer (el teléfono no se había desbloqueado); ahora sí.
        fixture.authenticator.rotate(to: "guardado")
        session.restoreIfNeeded()

        #expect(session.isSignedIn)
        #expect(session.generation == 1)
        #expect(await session.credential() == .token("guardado"))
        await eventually { fixture.log.count("device.sync(signedIn: true)") == 1 }
    }

    // MARK: - La llave de la cuenta

    @Test func theAccountKeyIsAFingerprintThatCannotBeTurnedBack() {
        let id = "6f1c2b9e-3d4a-4c1e-9a7b-2f8e5d6c4b3a"
        let key = AccountFeature.accountKey(for: id)

        #expect(key == Hashing.sha256Hex("amistad-cuenta:\(id)"))
        #expect(key.count == 64 && key.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        #expect(!key.contains(id) && !key.contains("6f1c2b9e"), "No lleva el identificador")
        #expect(AccountFeature.accountKey(for: id) == key, "La misma cuenta, la misma llave")
        #expect(AccountFeature.accountKey(for: "6f1c2b9e-3d4a-4c1e-9a7b-2f8e5d6c4b3b") != key)
    }

    @Test func theSessionKeyIsTheSameWhileTheAccountIsAndOnlyWithASession() async throws {
        let fixture = SessionFixture()
        let session = fixture.session

        // El servicio ya tiene la sesión guardada, pero la app todavía no la abre: sin sesión no hay llave.
        fixture.authenticator.rotate(to: "guardado")
        #expect(fixture.authenticator.accountKey != nil)
        #expect(session.accountKey == nil)

        session.restoreIfNeeded()
        let key = try #require(session.accountKey)
        #expect(key == AccountFeature.accountKey(for: "usuario-a"))

        // El token se renueva: la cuenta es la misma.
        fixture.authenticator.rotate(to: "renovado")
        #expect(session.accountKey == key)

        await session.signOut()
        #expect(session.accountKey == nil)

        // Entra otra cuenta: otra llave.
        fixture.authenticator.use(account: "usuario-b")
        try await session.signInWithGoogle()
        #expect(session.accountKey == AccountFeature.accountKey(for: "usuario-b"))
    }

    @Test func returningToTheForegroundWithoutASavedSessionDoesNothing() {
        let fixture = SessionFixture()
        fixture.session.restoreIfNeeded()
        #expect(!fixture.session.isSignedIn)
        #expect(fixture.session.generation == 0)

        let signedIn = SessionFixture(token: "guardado")
        signedIn.session.restoreIfNeeded()
        #expect(signedIn.session.generation == 0)
    }

    // MARK: - A: la API nunca destruye la sesión

    /// A1: el rechazo de un token que ya no es el vigente se ignora.
    @Test func aRejectedOldTokenIsIgnored() async {
        let fixture = SessionFixture(token: "nuevo")

        #expect(await fixture.session.tokenRejected("viejo") == .unverified)

        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(fixture.log.count("auth.signOut") == 0)
    }

    /// A1, de punta a punta: Supabase renovó el token mientras la llamada iba en camino.
    @Test func theAPIRejectingAnOldTokenLeavesTheSessionAlone() async throws {
        let fixture = SessionFixture(token: "viejo")
        let authenticator = fixture.authenticator
        let api = fixture.api { request in
            if request.header("Authorization") == "Bearer viejo" {
                authenticator.rotate(to: "nuevo")
                return Reply.unauthenticated
            }
            return (try? Reply.sample("Me.full")) ?? Data()
        }
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await reason { try await repository.me() } == .sessionUnverified)

        #expect(api.requests.count == 1)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.refresh") == 0)

        // La siguiente llamada ya va con el token vigente.
        _ = try await repository.me()
        #expect(api.requests.last?.header("Authorization") == "Bearer nuevo")
    }

    /// `auth_unavailable` (HTTP 503): la API no pudo comprobar ningún token. No es la sesión: no se pide renovar ni
    /// se cierra, aunque el servicio diría que ya no existe; la llamada falla como «no se pudo verificar».
    @Test func authUnavailableNeitherRenewsNorEndsTheSession() async throws {
        let fixture = SessionFixture(token: "vigente")
        fixture.authenticator.answerRefresh(with: .sessionEnded)
        let api = RecordingAPI(
            tokenProvider: AccountFeature.tokenProvider(for: fixture.session),
            respondHTTP: { _ in (503, Reply.authUnavailable) }
        )
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await reason { try await repository.me() } == .sessionUnverified)

        #expect(api.requests.count == 1)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(fixture.log.count("auth.signOut") == 0)
    }

    /// A2: el token vigente rechazado y Supabase dice que la sesión ya no existe: se cierra, una vez, con
    /// el aviso.
    @Test func whenTheServiceSaysTheSessionIsGoneItEndsOnce() async throws {
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        fixture.authenticator.answerRefresh(with: .sessionEnded)
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await reason { try await repository.me() } == .unauthenticated)

        #expect(api.requests.count == 1)
        #expect(api.requests.first?.header("Authorization") == "Bearer vigente")
        #expect(!session.isSignedIn)
        #expect(session.notice == .expired)
        #expect(fixture.log.count("auth.refresh") == 1)
        #expect(fixture.log.count("auth.signOut") == 1)
        // El teléfono no se da de baja: el token ya no sirve para eso.
        #expect(fixture.log.events.filter { $0.hasPrefix("device.") }.isEmpty)

        // Sin sesión, la siguiente llamada sale sin token y no vuelve a avisar ni a cerrar.
        session.dismissNotice()
        _ = await reason { try await repository.me() }
        #expect(api.requests.count == 2)
        #expect(api.requests.last?.header("Authorization") == nil)
        #expect(session.notice == nil)
        #expect(fixture.log.count("auth.refresh") == 1)
        #expect(fixture.log.count("auth.signOut") == 1)
    }

    /// A2: el token vigente rechazado y Supabase lo renueva: la misma petición se repite una vez, igual,
    /// con su `Idempotency-Key`, y pasa.
    @Test func aRenewedSessionRepeatsTheRequestOnceExactly() async throws {
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        let api = fixture.api { request in
            request.header("Authorization") == "Bearer vigente"
                ? Reply.unauthenticated
                : (try? Reply.sample("UpdateMe.full")) ?? Data()
        }
        let key = UUID()

        let saved = try await api.client.perform(
            Operations.updateMe,
            variables: GraphQLAccountRepository.variables(for: ProfileChanges(name: "Ana Torres")),
            idempotencyKey: key
        )

        #expect(saved.updateMe.toDomain().name == "Me.name")
        #expect(api.requests.count == 2)
        let original = try #require(api.requests.first)
        let retry = try #require(api.requests.last)
        #expect(original.header("Authorization") == "Bearer vigente")
        #expect(retry.header("Authorization") == "Bearer token-1")
        #expect(retry.body == original.body)
        #expect(retry.headers(without: ["Authorization"]) == original.headers(without: ["Authorization"]))
        #expect(retry.header("Idempotency-Key") == key.uuidString.lowercased())
        #expect(fixture.log.count("auth.refresh") == 1)
        #expect(session.isSignedIn)
        #expect(session.notice == nil)
        #expect(await session.credential() == .token("token-1"))
    }

    /// A2: el token recién renovado también se rechaza: la llamada falla con `sessionUnverified`, sin otro
    /// reintento, y la sesión sigue.
    @Test func aRenewedTokenRejectedAgainFailsWithoutEndingTheSession() async {
        let fixture = SessionFixture(token: "vigente")
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await reason { try await repository.me() } == .sessionUnverified)

        #expect(api.requests.map { $0.header("Authorization") } == ["Bearer vigente", "Bearer token-1"])
        #expect(fixture.log.count("auth.refresh") == 1)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.signOut") == 0)
    }

    /// A2: no se pudo renovar (sin conexión, el servicio falló): la llamada falla y la sesión sigue.
    @Test func aRenewalThatFailsKeepsTheSession() async {
        let fixture = SessionFixture(token: "vigente")
        fixture.authenticator.answerRefresh(with: .failed)
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await reason { try await repository.me() } == .sessionUnverified)

        #expect(api.requests.count == 1)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.signOut") == 0)
    }

    /// A3: hay sesión pero no token: la llamada va sin él y un `unauthenticated` no cierra nada.
    @Test func withoutATokenTheAPIRejectionIsUnverified() async {
        let fixture = SessionFixture(token: "vigente")
        fixture.authenticator.answerTokens(with: .unavailable)
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await reason { try await repository.me() } == .sessionUnverified)

        #expect(api.requests.count == 1)
        #expect(api.requests.first?.header("Authorization") == nil)
        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
    }

    /// A4: rechazos simultáneos del mismo token comparten una sola renovación.
    @Test func concurrentRejectionsShareOneRenewal() async throws {
        let refreshes = Gate<RefreshResult>()
        let fixture = SessionFixture(token: "vigente", refreshGate: refreshes)
        let api = fixture.api { request in
            request.header("Authorization") == "Bearer vigente"
                ? Reply.unauthenticated
                : (try? Reply.sample("Me.full")) ?? Data()
        }
        let repository = AccountFeature.liveRepository(api: api.client)

        async let first = repository.me()
        async let second = repository.me()
        await refreshes.requested()
        // Las dos llamadas esperan la misma renovación antes de que termine.
        await eventually { fixture.session.rejectionsWaiting == 2 }
        await refreshes.answer(.renewed("nuevo"))
        _ = try await (first, second)

        #expect(fixture.log.count("auth.refresh") == 1)
        #expect(api.requests.compactMap { $0.header("Authorization") }.sorted() == [
            "Bearer nuevo", "Bearer nuevo", "Bearer vigente", "Bearer vigente",
        ])
        #expect(fixture.session.isSignedIn)
    }

    /// A4: un rechazo del mismo token que llega cuando la renovación ya terminó bien usa su resultado, sin
    /// límite de tiempo.
    @Test func aLateRejectionOfTheSameTokenReusesTheRenewal() async {
        let clock = ManualClock()
        let fixture = SessionFixture(token: "vigente", clock: clock)

        #expect(await fixture.session.tokenRejected("vigente") == .retry("token-1"))
        #expect(await fixture.session.tokenRejected("vigente") == .retry("token-1"))
        clock.advance(by: .seconds(600))
        #expect(await fixture.session.tokenRejected("vigente") == .retry("token-1"))

        #expect(fixture.log.count("auth.refresh") == 1)
    }

    // MARK: - Enfriamiento después de renovar

    /// El token recién renovado también se rechaza: dentro del enfriamiento no se pide otra renovación;
    /// pasado, sí.
    @Test func theRenewedTokenRejectedWithinTheCooldownAsksForNoOtherRenewal() async {
        let clock = ManualClock()
        let fixture = SessionFixture(token: "vigente", clock: clock)
        let session = fixture.session

        #expect(await session.tokenRejected("vigente") == .retry("token-1"))
        #expect(await session.tokenRejected("token-1") == .unverified)
        clock.advance(by: .seconds(29))
        #expect(await session.tokenRejected("token-1") == .unverified)
        #expect(fixture.log.count("auth.refresh") == 1)

        clock.advance(by: .seconds(2))
        #expect(await session.tokenRejected("token-1") == .retry("token-2"))
        #expect(fixture.log.count("auth.refresh") == 2)
        #expect(session.isSignedIn)
        #expect(session.notice == nil)
    }

    /// Una renovación que falló no se repite dentro del enfriamiento, aunque el servicio ya conteste;
    /// pasado, el siguiente rechazo del token vigente lo intenta de nuevo.
    @Test func aFailedRenewalIsNotRepeatedWithinTheCooldown() async {
        let clock = ManualClock()
        let fixture = SessionFixture(token: "vigente", clock: clock)
        let session = fixture.session
        fixture.authenticator.answerRefresh(with: .failed)

        #expect(await session.tokenRejected("vigente") == .unverified)
        fixture.authenticator.answerRefresh(with: nil)
        clock.advance(by: .seconds(29))
        #expect(await session.tokenRejected("vigente") == .unverified)
        #expect(fixture.log.count("auth.refresh") == 1)

        clock.advance(by: .seconds(2))
        #expect(await session.tokenRejected("vigente") == .retry("token-1"))
        #expect(fixture.log.count("auth.refresh") == 2)
        #expect(session.isSignedIn)
    }

    /// Una renovación que pasó el tope cuenta como fallida: tampoco se repite dentro del enfriamiento.
    @Test func aRenewalPastTheDeadlineIsNotRepeatedWithinTheCooldown() async {
        let clock = ManualClock()
        let refreshes = Gate<RefreshResult>()
        let fixture = SessionFixture(token: "vigente", timeout: .milliseconds(50), clock: clock, refreshGate: refreshes)
        let session = fixture.session

        #expect(await session.tokenRejected("vigente") == .unverified)
        clock.advance(by: .seconds(29))
        #expect(await session.tokenRejected("vigente") == .unverified)
        #expect(fixture.log.count("auth.refresh") == 1)

        // Pasado el enfriamiento se vuelve a pedir (y vuelve a pasar el tope).
        clock.advance(by: .seconds(2))
        #expect(await session.tokenRejected("vigente") == .unverified)
        #expect(fixture.log.count("auth.refresh") == 2)
        #expect(session.isSignedIn)
        for _ in 0..<2 {
            await refreshes.requested()
            await refreshes.answer(.failed)
        }
    }

    /// Una renovación que devuelve el mismo token que se rechazó no renovó: cuenta como fallida. Las
    /// llamadas fallan sin repetirse con ese mismo token, no se pide otra renovación dentro del
    /// enfriamiento, y pasado este (una hora después) el siguiente rechazo sí la pide.
    @Test func aRenewalThatReturnsTheSameTokenCountsAsFailed() async {
        let clock = ManualClock()
        let fixture = SessionFixture(token: "vigente", clock: clock)
        fixture.authenticator.answerRefresh(with: .renewed("vigente"))
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        for _ in 0..<3 {
            #expect(await reason { try await repository.me() } == .sessionUnverified)
        }
        #expect(api.requests.count == 3)
        #expect(fixture.log.count("auth.refresh") == 1)

        clock.advance(by: .seconds(3600))
        #expect(await reason { try await repository.me() } == .sessionUnverified)
        #expect(api.requests.count == 4)
        #expect(fixture.log.count("auth.refresh") == 2)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
    }

    /// De punta a punta, con la API rechazando todo: cinco llamadas cuestan una renovación, no cinco.
    @Test func whileTheAPIKeepsRejectingCallsDoNotEachForceARenewal() async {
        let fixture = SessionFixture(token: "vigente")
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        for _ in 0..<5 {
            #expect(await reason { try await repository.me() } == .sessionUnverified)
        }

        #expect(fixture.log.count("auth.refresh") == 1)
        // La primera se repitió una vez con el token renovado; las demás ya no.
        #expect(api.requests.count == 6)
        #expect(api.requests.dropFirst().allSatisfy { $0.header("Authorization") == "Bearer token-1" })
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
    }

    /// Una llamada que salió con la cuenta anterior (se salió y se entró con otra mientras iba en camino):
    /// su rechazo no se repite con el token de la cuenta de ahora.
    @Test func aRejectionFromThePreviousAccountIsNotRetriedWithTheNewOne() async throws {
        let fixture = SessionFixture(token: "de-a")
        let session = fixture.session
        let inFlight = Gate<Void>()
        let api = RecordingAPI(
            tokenProvider: HeldTokens(session: AccountFeature.tokenProvider(for: session), held: inFlight)
        ) { request in
            request.header("Authorization") == "Bearer de-a" ? Reply.unauthenticated : (try? Reply.sample("Me.full")) ?? Data()
        }
        let repository = AccountFeature.liveRepository(api: api.client)

        let call = Task { await reason { try await repository.me() } }
        await inFlight.requested()
        await session.signOut()
        try await session.signInWithGoogle()
        await inFlight.answer(())

        #expect(await call.value == .sessionUnverified)
        #expect(api.requests.map { $0.header("Authorization") } == ["Bearer de-a"])
        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(session.isSignedIn)
        #expect(await session.credential() == .token("token-1"))
    }

    /// A5: si el servicio tarda más del tope en dar el token, la llamada va sin él y la sesión no se toca.
    @Test func aSlowTokenIsTreatedAsUnavailable() async {
        let tokens = Gate<AccessTokenState>()
        let fixture = SessionFixture(token: "vigente", timeout: .milliseconds(50), tokenGate: tokens)
        let api = fixture.api { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        #expect(await fixture.session.credential() == .unavailable)
        #expect(await reason { try await repository.me() } == .sessionUnverified)

        #expect(api.requests.first?.header("Authorization") == nil)
        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        // Las dos llamadas usaron la misma petición de token, que sigue en camino.
        #expect(fixture.log.count("auth.token") == 1)
        await tokens.requested()
        await tokens.answer(.valid("tarde"))
    }

    /// A5: una renovación que tarda más del tope cuenta como no verificada.
    @Test func aSlowRenewalIsUnverified() async {
        let refreshes = Gate<RefreshResult>()
        let fixture = SessionFixture(token: "vigente", timeout: .milliseconds(50), refreshGate: refreshes)

        #expect(await fixture.session.tokenRejected("vigente") == .unverified)

        #expect(fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        await refreshes.requested()
        await refreshes.answer(.failed)
    }

    /// Si al pedir el token Supabase ya no tiene la sesión, se cierra una sola vez con el aviso, aunque
    /// dos llamadas lo pidieran a la vez.
    @Test func aSessionTheServiceNoLongerHasExpiresOnce() async {
        let tokens = Gate<AccessTokenState>()
        let fixture = SessionFixture(token: "guardado", tokenGate: tokens)
        let session = fixture.session

        let first = Task { await session.credential() }
        let second = Task { await session.credential() }
        await tokens.requested()
        // Las dos están en vuelo, esperando la misma petición.
        await eventually { session.credentialsWaiting == 2 }
        await tokens.answer(.signedOut)
        #expect(await [first.value, second.value] == [.signedOut, .signedOut])
        #expect(fixture.log.count("auth.token") == 1)

        #expect(!session.isSignedIn)
        #expect(session.notice == .expired)
        #expect(fixture.log.count("auth.signOut") == 1)
        #expect(fixture.log.events.filter { $0.hasPrefix("device.") }.isEmpty)

        session.dismissNotice()
        #expect(session.notice == nil)
    }

    @Test func signingInAgainClearsTheNotice() async throws {
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        fixture.authenticator.answerRefresh(with: .sessionEnded)
        #expect(await session.tokenRejected("vigente") == .sessionEnded)
        #expect(session.notice == .expired)

        fixture.authenticator.answerRefresh(with: nil)
        try await session.signInWithGoogle()

        #expect(session.isSignedIn)
        #expect(session.notice == nil)
    }

    // MARK: - C: salir siempre se puede

    /// La API rechaza la baja del teléfono: se sale igual, sin el aviso de sesión vencida y sin renovar.
    @Test func aVoluntarySignOutWithTheUnregisterRejectedEndsQuietly() async {
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        let api = fixture.api { _ in Reply.unauthenticated }
        fixture.device.unregisterWork = {
            // La baja, como cualquier llamada con el token de la sesión.
            _ = try? await api.client.perform(Operations.me)
        }

        await session.signOut()

        #expect(api.requests.count == 1)
        #expect(api.requests.first?.header("Authorization") == "Bearer vigente")
        #expect(!session.isSignedIn)
        #expect(session.notice == nil)
        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(fixture.log.count("auth.signOut") == 1)
    }

    /// La baja que no contesta tiene tope: se sale igual.
    ///
    /// No depende de qué tan rápido arranque la baja: con la máquina cargada, el tope puede vencer antes de que la baja
    /// llegue a su espera (antes la prueba esperaba esa petición y fallaba). La baja colgada se suelta al final, haya
    /// llegado o no.
    @Test func aStuckUnregisterDoesNotBlockSigningOut() async {
        let stuck = Latch()
        let fixture = SessionFixture(token: "vigente", timeout: .milliseconds(50))
        fixture.device.unregisterWork = { await stuck.wait() }

        await fixture.session.signOut()

        #expect(!fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.signOut") == 1)
        await stuck.open()
    }

    /// Dos «Cerrar sesión» a la vez: un solo cierre, que los dos esperan.
    @Test func twoConcurrentSignOutsCloseOnce() async {
        let unregistered = Gate<Void>()
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        fixture.device.unregisterWork = { try? await unregistered.wait() }

        let first = Task { await session.signOut() }
        await unregistered.requested()
        let second = Task { await session.signOut() }
        // La segunda se une a la primera, que sigue en curso (la baja no ha contestado).
        await eventually { session.signOutsJoined == 1 }
        #expect(session.isSigningOut)
        #expect(session.isSignedIn)

        await unregistered.answer(())
        await first.value
        await second.value

        #expect(!session.isSignedIn)
        #expect(!session.isSigningOut)
        #expect(session.notice == nil)
        #expect(fixture.log.count("device.unregister(signedIn: true)") == 1)
        #expect(fixture.log.count("auth.signOut") == 1)
    }

    /// Salir mientras una llamada va en camino: su rechazo, cuando llega, ya no renueva ni avisa.
    @Test func signingOutWithARequestInFlight() async {
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        let inFlight = Gate<Void>()
        let api = RecordingAPI(
            tokenProvider: HeldTokens(session: AccountFeature.tokenProvider(for: session), held: inFlight)
        ) { _ in Reply.unauthenticated }
        let repository = AccountFeature.liveRepository(api: api.client)

        let call = Task { await reason { try await repository.me() } }
        // La llamada ya lleva el token de la sesión.
        await inFlight.requested()
        await session.signOut()
        await inFlight.answer(())

        #expect(await call.value == .sessionUnverified)
        #expect(api.requests.first?.header("Authorization") == "Bearer vigente")
        #expect(!session.isSignedIn)
        #expect(session.notice == nil)
        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(fixture.log.count("auth.signOut") == 1)
    }

    /// Un rechazo que llega mientras se sale tampoco renueva.
    @Test func aRejectionWhileSigningOutIsUnverified() async {
        let unregistered = Gate<Void>()
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        fixture.device.unregisterWork = { try? await unregistered.wait() }

        let signingOut = Task { await session.signOut() }
        await unregistered.requested()
        #expect(await session.tokenRejected("vigente") == .unverified)
        await unregistered.answer(())
        await signingOut.value

        #expect(fixture.log.count("auth.refresh") == 0)
        #expect(session.notice == nil)
    }

    /// Salir mientras la sesión se cerraba sola: quien pidió salir no ve «Tu sesión terminó».
    @Test func aSignOutThatJoinsAnExpiryShowsNoNotice() async {
        let forgotten = Gate<Void>()
        let fixture = SessionFixture(token: "vigente", signOutGate: forgotten)
        let session = fixture.session
        fixture.authenticator.answerRefresh(with: .sessionEnded)

        // La sesión se está cerrando sola (Supabase dijo que ya no existe) cuando la persona pide salir.
        let rejection = Task { await session.tokenRejected("vigente") }
        await forgotten.requested()
        let signingOut = Task { await session.signOut() }
        // La salida alcanza al cierre en curso, que espera a Supabase.
        await eventually { session.signOutsJoined == 1 }
        await forgotten.answer(())
        await signingOut.value

        #expect(await rejection.value == .sessionEnded)
        #expect(!session.isSignedIn)
        #expect(session.notice == nil)
        #expect(fixture.log.count("auth.signOut") == 1)
        #expect(fixture.log.count("device.unregister(signedIn: true)") == 0)
    }

    /// Salir con una renovación en camino: cuando contesta (aunque renueve), ya no abre nada, no avisa y no
    /// vuelve a guardar la sesión.
    @Test func signingOutDuringARenewal() async {
        let refreshes = Gate<RefreshResult>()
        let fixture = SessionFixture(token: "vigente", refreshGate: refreshes)
        let session = fixture.session

        let rejection = Task { await session.tokenRejected("vigente") }
        await refreshes.requested()
        await session.signOut()
        #expect(!session.isSignedIn)

        await refreshes.answer(.renewed("nuevo"))

        #expect(await rejection.value == .unverified)
        #expect(session.notice == nil)
        #expect(!fixture.authenticator.hasSession)
        session.restoreIfNeeded()
        #expect(!session.isSignedIn)
        #expect(fixture.log.count("auth.refresh") == 1)
        #expect(fixture.log.count("auth.signOut") == 1)
    }

    // MARK: - Lo que pasó su tope no actúa sobre la sesión siguiente

    /// El registro de la cuenta A se cuelga y la salida pasa su tope. Si el registro termina cuando ya entró
    /// B, la salida abandonada ya no da de baja: le quitaría el teléfono a B.
    @Test func anAbandonedUnregisterDoesNotReachTheNextAccount() async throws {
        let fixture = SessionFixture(timeout: .milliseconds(50))
        let session = fixture.session
        let registration = Gate<Void>()
        let first = Flag()
        fixture.device.syncWork = {
            if !first.isSet {
                first.set()
                try? await registration.wait()
            }
        }

        try await session.signInWithGoogle()
        await registration.requested()
        await session.signOut()
        #expect(!session.isSignedIn)
        try await session.signInWithGoogle()
        await eventually { fixture.log.count("device.sync(signedIn: true)") == 2 }

        await registration.answer(())
        // Lo que haría la salida abandonada pasaría en este momento.
        try await Task.sleep(for: .milliseconds(100))

        #expect(fixture.log.count("device.unregister(signedIn: true)") == 0)
        #expect(fixture.log.count("device.unregister(signedIn: false)") == 0)
        #expect(session.isSignedIn)
    }

    /// Cerrar la sesión cancela su registro del teléfono: si iba en camino cuando entró otra cuenta, ya no
    /// sigue a nombre de la anterior.
    @Test func closingTheSessionCancelsItsRegistration() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        let registration = Gate<Void>()
        let first = Flag()
        let cancelled = Recorded<Bool>()
        fixture.device.syncWork = {
            if !first.isSet {
                first.set()
                try? await registration.wait()
            }
            // Como `PushManager`: antes de llamar a la API, revisa si ya lo cancelaron.
            cancelled.append(Task.isCancelled)
        }

        try await session.signInWithGoogle()
        await registration.requested()
        // La cuenta A se borra: la sesión se cierra sin esperar al registro.
        await session.endAfterDeletion()
        try await session.signInWithGoogle()
        await eventually { cancelled.values == [false] }

        await registration.answer(())
        await eventually { cancelled.values.count == 2 }
        // El de B siguió; el de A, cuando por fin siguió, ya estaba cancelado.
        #expect(cancelled.values == [false, true])
    }

    // MARK: - Una sola petición de token

    /// Las llamadas que piden el token a la vez comparten una petición al servicio.
    @Test func concurrentCallsShareOneTokenRequest() async {
        let tokens = Gate<AccessTokenState>()
        let fixture = SessionFixture(token: "vigente", tokenGate: tokens)
        let session = fixture.session

        let calls = (0..<3).map { _ in Task { await session.credential() } }
        await tokens.requested()
        await eventually { session.credentialsWaiting == 3 }
        await tokens.answer(.valid("vigente"))

        for call in calls {
            #expect(await call.value == .token("vigente"))
        }
        #expect(fixture.log.count("auth.token") == 1)
    }

    /// Con el servicio colgado, solo la primera llamada espera el tope: quien llega cuando la petición ya lo
    /// pasó sigue de inmediato sin token. Cuando la petición termina, la siguiente llamada pide otra.
    @Test func aRequestPastItsDeadlineDoesNotMakeEachCallWait() async {
        let clock = ManualClock()
        let tokens = Gate<AccessTokenState>()
        let fixture = SessionFixture(token: "vigente", clock: clock, tokenGate: tokens)
        let session = fixture.session

        let waiting = Task { await session.credential() }
        await tokens.requested()
        clock.advance(by: .seconds(9))

        // Contestan sin esperar a la petición colgada: cuando regresan, sigue abierta (sin un margen de reloj de pared,
        // que en una máquina cargada podía fallar sin motivo). Si esperaran, la petición vencería antes (la compuerta).
        #expect(await session.credential() == .unavailable)
        #expect(await session.credential() == .unavailable)
        await tokens.requested()
        #expect(fixture.log.count("auth.token") == 1)
        #expect(session.isSignedIn)

        await tokens.answer(.valid("tarde"))
        #expect(await waiting.value == .token("tarde"))

        let next = Task { await session.credential() }
        await tokens.requested()
        #expect(fixture.log.count("auth.token") == 2)
        await tokens.answer(.valid("nuevo"))
        #expect(await next.value == .token("nuevo"))
    }

    /// La petición de token de la cuenta anterior, todavía colgada, no la comparte la que entró después:
    /// esta pide la suya. Si la compartiera, la llamada de B saldría con el token de A.
    @Test func aTokenRequestDoesNotCrossToTheNextAccount() async throws {
        let tokens = Gate<AccessTokenState>()
        let fixture = SessionFixture(token: "de-a", tokenGate: tokens)
        let session = fixture.session

        let fromA = Task { await session.credential() }
        await tokens.requested()
        await session.signOut()
        try await session.signIn(devToken: "de-b")
        let fromB = Task { await session.credential() }
        await eventually { session.credentialsWaiting == 2 }

        // La petición más vieja es la de A.
        await tokens.answer(.valid("de-a"))
        #expect(await fromA.value == .unavailable)
        await eventually { fixture.log.count("auth.token") == 2 }
        if fixture.log.count("auth.token") == 2 {
            await tokens.requested()
            await tokens.answer(.valid("de-b"))
        }

        #expect(await fromB.value == .token("de-b"))
        #expect(fixture.log.count("auth.token") == 2)
    }

    // MARK: - Volver al frente mientras se entra

    /// El servicio ya guardó la sesión pero la entrada no ha terminado: volver al frente no la abre (la
    /// abre la entrada, una vez).
    @Test func returningToTheForegroundDuringASignInOpensNothing() async throws {
        let signIn = Gate<Void>()
        let fixture = SessionFixture(signInGate: signIn)
        let session = fixture.session

        let signingIn = Task { try await session.signInWithGoogle() }
        await signIn.requested()
        #expect(fixture.authenticator.hasSession)

        session.restoreIfNeeded()
        #expect(!session.isSignedIn)
        #expect(session.generation == 0)

        await signIn.answer(())
        try await signingIn.value
        #expect(session.isSignedIn)
        #expect(session.generation == 1)
        await eventually { fixture.log.count("device.sync(signedIn: true)") == 1 }
        // Un rato después sigue habiendo un solo registro.
        try await Task.sleep(for: .milliseconds(20))
        #expect(fixture.log.count("device.sync(signedIn: true)") == 1)
    }

    /// Una entrada que terminó ya no detiene a volver al frente: si después de salir aparece una sesión
    /// guardada, se abre.
    @Test func afterASignInReturningToTheForegroundStillOpensASavedSession() async throws {
        let fixture = SessionFixture()
        let session = fixture.session
        try await session.signInWithGoogle()
        await session.signOut()
        #expect(!session.isSignedIn)

        fixture.authenticator.rotate(to: "guardado")
        session.restoreIfNeeded()

        #expect(session.isSignedIn)
        #expect(await session.credential() == .token("guardado"))
    }

    /// Lo mismo después de una entrada que falla.
    @Test func afterAFailedSignInReturningToTheForegroundStillOpensASavedSession() async {
        let fixture = SessionFixture()
        let session = fixture.session
        fixture.authenticator.failSignIn(with: .offline)
        await #expect(throws: SignInError.offline) { try await session.signInWithGoogle() }
        #expect(!session.isSignedIn)

        fixture.authenticator.rotate(to: "guardado")
        session.restoreIfNeeded()

        #expect(session.isSignedIn)
        #expect(session.generation == 1)
    }
}

/// Algo que se marca una vez, desde la prueba o desde un closure del registro falso.
@MainActor
private final class Flag {
    private(set) var isSet = false

    func set() {
        isSet = true
    }
}

/// Lo que fue pasando, en orden, visto desde un closure.
@MainActor
private final class Recorded<Value> {
    private(set) var values: [Value] = []

    func append(_ value: Value) {
        values.append(value)
    }
}

/// Una espera que no hace caso de la cancelación (una baja colgada de verdad) y que se suelta cuando la prueba quiere,
/// haya llegado antes o después.
private actor Latch {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting = []
    }
}
