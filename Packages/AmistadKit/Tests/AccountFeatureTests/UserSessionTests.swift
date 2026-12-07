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

    init(
        token: String? = nil,
        timeout: Duration = .seconds(8),
        tokenGate: Gate<AccessTokenState>? = nil,
        refreshGate: Gate<RefreshResult>? = nil,
        signOutGate: Gate<Void>? = nil
    ) {
        log = EventLog()
        authenticator = FakeAuthenticator(
            log: log,
            token: token,
            tokenGate: tokenGate,
            refreshGate: refreshGate,
            signOutGate: signOutGate
        )
        session = UserSession(authenticator: authenticator, timeout: timeout)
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

    /// A4: un rechazo del mismo token que llega cuando la renovación ya terminó usa su resultado.
    @Test func aLateRejectionOfTheSameTokenReusesTheRenewal() async {
        let fixture = SessionFixture(token: "vigente")

        #expect(await fixture.session.tokenRejected("vigente") == .retry("token-1"))
        #expect(await fixture.session.tokenRejected("vigente") == .retry("token-1"))

        #expect(fixture.log.count("auth.refresh") == 1)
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
        for _ in 0..<2 {
            await tokens.requested()
            await tokens.answer(.valid("tarde"))
        }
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

    /// Si al pedir el token Supabase ya no tiene la sesión, se cierra una sola vez con el aviso.
    @Test func aSessionTheServiceNoLongerHasExpiresOnce() async {
        let fixture = SessionFixture(token: "guardado")
        let session = fixture.session
        fixture.authenticator.answerTokens(with: .signedOut)

        async let first = session.credential()
        async let second = session.credential()
        #expect(await [first, second] == [.signedOut, .signedOut])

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
    @Test func aStuckUnregisterDoesNotBlockSigningOut() async {
        let stuck = Gate<Void>()
        let fixture = SessionFixture(token: "vigente", timeout: .milliseconds(50))
        fixture.device.unregisterWork = { try? await stuck.wait() }

        await fixture.session.signOut()

        #expect(!fixture.session.isSignedIn)
        #expect(fixture.session.notice == nil)
        #expect(fixture.log.count("auth.signOut") == 1)
        await stuck.requested()
        await stuck.answer(())
    }

    /// Dos «Cerrar sesión» a la vez: un solo cierre, que los dos esperan.
    @Test func twoConcurrentSignOutsCloseOnce() async {
        let unregistered = Gate<Void>()
        let fixture = SessionFixture(token: "vigente")
        let session = fixture.session
        fixture.device.unregisterWork = { try? await unregistered.wait() }

        async let first: Void = session.signOut()
        async let second: Void = session.signOut()
        await unregistered.requested()
        #expect(session.isSigningOut)
        #expect(session.isSignedIn)

        await unregistered.answer(())
        _ = await (first, second)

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
        // Que la salida alcance al cierre en curso antes de que termine.
        await Task.yield()
        await Task.yield()
        await forgotten.answer(())
        await signingOut.value

        #expect(await rejection.value == .sessionEnded)
        #expect(!session.isSignedIn)
        #expect(session.notice == nil)
        #expect(fixture.log.count("auth.signOut") == 1)
        #expect(fixture.log.count("device.unregister(signedIn: true)") == 0)
    }
}
