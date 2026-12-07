import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

@MainActor
@Suite("Cuenta: iniciar sesión")
struct SignInViewModelTests {
    private func makeModel(
        providers: [SignInProvider] = [.apple, .google],
        nonces: any AppleNonceProviding = AppleNonceGenerator(),
        allowsDevToken: Bool = false
    ) -> (SignInViewModel, FakeAccountSession) {
        let session = FakeAccountSession(isSignedIn: false, providers: providers)
        return (SignInViewModel(session: session, nonces: nonces, allowsDevToken: allowsDevToken), session)
    }

    // MARK: Apple

    @Test func appleSendsTheRawNonceAfterCheckingTheToken() async throws {
        let (model, session) = makeModel()
        let hashed = model.prepareApple()
        #expect(hashed.count == 64)

        let token = identityToken(nonce: hashed)
        await model.finishApple(.credential(identityToken: token, fullName: "Ana Torres"))

        #expect(model.didSignIn)
        #expect(model.status == .idle)
        let call = try #require(session.calls.first)
        guard case .apple(let sentToken, let raw, let fullName) = call else {
            Issue.record("se esperaba entrar con Apple, llegó \(call)")
            return
        }
        #expect(sentToken == token)
        #expect(raw.count == AppleNonceGenerator.length)
        #expect(AppleNonceGenerator.nonce(raw: raw).hashed == hashed)
        #expect(fullName == "Ana Torres")
    }

    @Test func aTokenForAnotherNonceIsRejected() async {
        let (model, session) = makeModel()
        _ = model.prepareApple()

        await model.finishApple(.credential(identityToken: identityToken(nonce: "otra-huella"), fullName: nil))

        #expect(session.calls.isEmpty)
        #expect(!model.didSignIn)
        #expect(model.errorMessage == "No pudimos confirmar tu cuenta de Apple. Inténtalo de nuevo.")
    }

    @Test func eachAttemptGetsANewNonce() async {
        let (model, session) = makeModel()
        let first = model.prepareApple()
        let second = model.prepareApple()
        #expect(first != second)

        // La respuesta al primer intento ya no sirve.
        await model.finishApple(.credential(identityToken: identityToken(nonce: first), fullName: nil))
        #expect(session.calls.isEmpty)
        #expect(model.errorMessage != nil)
    }

    @Test func appleWithoutTokenOrWithoutPreparingFails() async {
        let (model, session) = makeModel()
        await model.finishApple(.credential(identityToken: identityToken(nonce: "x"), fullName: nil))
        #expect(model.errorMessage == "No pudimos confirmar tu cuenta de Apple. Inténtalo de nuevo.")

        _ = model.prepareApple()
        await model.finishApple(.credential(identityToken: nil, fullName: nil))
        #expect(model.errorMessage == "No pudimos confirmar tu cuenta de Apple. Inténtalo de nuevo.")
        #expect(session.calls.isEmpty)
    }

    @Test func cancellingAppleIsNotAnError() async {
        let (model, session) = makeModel()
        _ = model.prepareApple()

        await model.finishApple(.cancelled)

        #expect(model.status == .idle)
        #expect(model.errorMessage == nil)
        #expect(!model.didSignIn)
        #expect(session.calls.isEmpty)
    }

    @Test func appleSheetFailing() async {
        let (model, _) = makeModel()
        _ = model.prepareApple()
        await model.finishApple(.failed)
        #expect(model.errorMessage == "No pudimos iniciar sesión. Inténtalo de nuevo.")
    }

    @Test func theServiceRejectingAppleShowsTheError() async {
        let (model, session) = makeModel(nonces: FixedAppleNonces())
        session.signInError = .offline
        _ = model.prepareApple()

        await model.finishApple(.credential(identityToken: "token", fullName: nil))

        #expect(session.calls == [.apple(identityToken: "token", nonce: "nonce", fullName: nil)])
        #expect(model.errorMessage == AppError(.offline).message)
        #expect(!model.didSignIn)

        // Al preparar el siguiente intento, el error se va.
        _ = model.prepareApple()
        #expect(model.status == .idle)
    }

    // MARK: Google

    @Test func googleSignsIn() async {
        let (model, session) = makeModel()
        await model.signInWithGoogle()
        #expect(session.calls == [.google])
        #expect(model.didSignIn)
        #expect(model.status == .idle)
    }

    @Test func cancellingGoogleIsNotAnError() async {
        let (model, session) = makeModel()
        session.signInError = .cancelled
        await model.signInWithGoogle()
        #expect(model.status == .idle)
        #expect(model.errorMessage == nil)
        #expect(!model.didSignIn)
    }

    @Test(arguments: [
        (SignInError.offline, "No hay conexión. Revisa tu internet e inténtalo de nuevo."),
        (.failed, "No pudimos iniciar sesión. Inténtalo de nuevo."),
        (.notConfigured, "El inicio de sesión no está configurado en esta versión."),
    ])
    func googleFailing(_ error: SignInError, _ message: String) async {
        let (model, session) = makeModel()
        session.signInError = error
        await model.signInWithGoogle()
        #expect(model.status == .failed(message))
        #expect(!model.didSignIn)
    }

    // MARK: Desarrollo y configuración

    @Test func devTokenIsTrimmed() async {
        let (model, session) = makeModel(allowsDevToken: true)
        #expect(!model.canSubmitDevToken)

        model.token = "  dev:1234 \n"
        #expect(model.canSubmitDevToken)
        await model.submitDevToken()

        #expect(session.calls == [.devToken("dev:1234")])
        #expect(model.didSignIn)
    }

    /// F7: un segundo toque mientras Google trabaja no abre otra hoja.
    @Test func googleIgnoresASecondTapWhileWorking() async {
        let (model, session) = makeModel()
        let pending = Gate<Void>()
        session.pendingSignIn = { try? await pending.wait() }

        let first = Task { await model.signInWithGoogle() }
        await pending.requested()
        #expect(model.isWorking)
        await model.signInWithGoogle()
        await pending.answer(())
        await first.value

        #expect(session.calls == [.google])
        #expect(model.didSignIn)
    }

    /// F2: sin permiso, el token de desarrollo no se manda aunque esté escrito.
    @Test func aDevTokenIsNotSentWhenNotAllowed() async {
        let (model, session) = makeModel(allowsDevToken: false)
        model.token = "dev:1234"
        #expect(!model.canSubmitDevToken)

        await model.submitDevToken()

        #expect(session.calls.isEmpty)
        #expect(!model.didSignIn)
    }

    /// F2: si la sesión no lo permite, entrar con el token falla y no abre sesión.
    @Test func aDevTokenTheSessionRefusesFails() async {
        let (model, session) = makeModel(allowsDevToken: true)
        session.allowsDevToken = false
        model.token = "dev:1234"

        await model.submitDevToken()

        #expect(session.calls == [.devToken("dev:1234")])
        #expect(!session.isSignedIn)
        #expect(!model.didSignIn)
        #expect(model.status == .failed("El inicio de sesión no está configurado en esta versión."))
    }

    @Test func providersDecideTheButtons() {
        let (both, _) = makeModel()
        #expect(both.offersApple && both.offersGoogle)
        #expect(both.configurationNotice == nil)

        let (appleOnly, _) = makeModel(providers: [.apple])
        #expect(appleOnly.offersApple && !appleOnly.offersGoogle)
    }

    @Test func withoutConfigurationThereAreNoButtonsAndANotice() {
        let (development, _) = makeModel(providers: [], allowsDevToken: true)
        #expect(!development.offersApple && !development.offersGoogle)
        #expect(development.configurationNotice?.contains("SUPABASE_URL y SUPABASE_ANON_KEY") == true)

        let (release, _) = makeModel(providers: [], allowsDevToken: false)
        #expect(release.configurationNotice == "El inicio de sesión estará disponible en la próxima versión.")
    }
}

@Suite("Cuenta: nonce de Apple")
struct AppleNonceTests {
    @Test func isRandomAndUsesOnlyAllowedCharacters() {
        let generator = AppleNonceGenerator()
        let nonces = (0..<50).map { _ in generator.make() }
        #expect(Set(nonces.map(\.raw)).count == 50)
        for nonce in nonces {
            #expect(nonce.raw.count == 32)
            #expect(nonce.raw.allSatisfy(AppleNonceGenerator.characters.contains))
            #expect(nonce.hashed == AppleNonceGenerator.nonce(raw: nonce.raw).hashed)
        }
    }

    @Test func theHashIsSha256InHex() {
        #expect(AppleNonceGenerator.nonce(raw: "abc").hashed == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(AppleNonce.sample.hashed == AppleNonceGenerator.nonce(raw: "nonce").hashed)
    }

    @Test func matchesOnlyTheTokenWithItsHash() {
        let generator = AppleNonceGenerator()
        let nonce = generator.make()
        #expect(generator.matches(identityToken: identityToken(nonce: nonce.hashed), nonce: nonce))
        #expect(!generator.matches(identityToken: identityToken(nonce: nonce.raw), nonce: nonce))
        #expect(!generator.matches(identityToken: identityToken(nonce: generator.make().hashed), nonce: nonce))
        #expect(!generator.matches(identityToken: identityToken(nonce: nil), nonce: nonce))
    }

    @Test func readsBase64URLWithoutPadding() {
        // «?» y «>» en el JSON dan «_» y «-» en base64url, y el largo deja la cuenta sin relleno.
        let nonce = "??????>>>>>>"
        let token = identityToken(nonce: nonce)
        #expect(token.split(separator: ".")[1].contains { $0 == "_" || $0 == "-" })
        #expect(AppleNonceGenerator.nonceClaim(of: token) == nonce)
    }

    @Test(arguments: ["", "uno.dos", "a.b.c.d", "a.@@@.c", "a.\(Data("no es json".utf8).base64EncodedString()).c"])
    func malformedTokensDoNotMatch(_ token: String) {
        #expect(AppleNonceGenerator.nonceClaim(of: token) == nil)
        #expect(!AppleNonceGenerator().matches(identityToken: token, nonce: .sample))
    }
}
