import AccountFeature
import Auth
import AuthenticationServices
import Foundation

/// El inicio de sesión con Supabase Auth, el mismo proyecto que valida la API. Es el único archivo que
/// importa su SDK (supabase-swift, solo el producto `Auth`).
///
/// Supabase guarda la sesión en el llavero y la renueva sola; aquí solo se le pide el token vigente antes
/// de cada llamada. Sin `SUPABASE_URL` o `SUPABASE_ANON_KEY` no hay proveedores: la app funciona sin
/// sesión y, en compilaciones de desarrollo, se entra con un token `dev:<uuid>` contra una API local.
final class SupabaseAuthenticator: Authenticator, @unchecked Sendable {
    private let client: AuthClient?
    private let allowsDevToken: Bool
    private let lock = NSLock()
    private var devToken: String?

    private static let devTokenAccount = "dev-token"

    /// - Parameters:
    ///   - url: la dirección del proyecto de Supabase (`https://<proyecto>.supabase.co`), o `nil` sin configurar.
    ///   - anonKey: su llave pública.
    ///   - callbackURL: a dónde vuelve la hoja web de Google (`<bundle id>://auth-callback`).
    init(url: URL?, anonKey: String, callbackURL: URL?, allowsDevToken: Bool) {
        if let url, !anonKey.isEmpty, let callbackURL {
            client = AuthClient(
                url: url.appendingPathComponent("auth/v1"),
                headers: ["Authorization": "Bearer \(anonKey)", "Apikey": anonKey],
                redirectToURL: callbackURL,
                storageKey: "amistad-auth",
                localStorage: KeychainLocalStorage(),
                emitLocalSessionAsInitialSession: true
            )
        } else {
            client = nil
        }
        self.allowsDevToken = allowsDevToken
        if allowsDevToken {
            devToken = Keychain.read(Self.devTokenAccount) ?? ProcessInfo.processInfo.environment["AMISTAD_DEV_TOKEN"]
        }
    }

    var providers: [SignInProvider] {
        client == nil ? [] : [.apple, .google]
    }

    var hasSession: Bool {
        currentToken != nil
    }

    var currentToken: String? {
        storedDevToken ?? client?.currentSession?.accessToken
    }

    func signInWithApple(identityToken: String, nonce: String) async throws {
        let client = try configured()
        do {
            try await client.signInWithIdToken(
                credentials: OpenIDConnectCredentials(provider: .apple, idToken: identityToken, nonce: nonce)
            )
        } catch {
            throw Self.signInError(error)
        }
        setDevToken(nil)
    }

    func signInWithGoogle() async throws {
        let client = try configured()
        do {
            // La hoja web del sistema (ASWebAuthenticationSession), con PKCE. Vuelve a `redirectToURL`.
            try await client.signInWithOAuth(provider: .google)
        } catch {
            throw Self.signInError(error)
        }
        setDevToken(nil)
    }

    func signIn(devToken: String) async {
        guard allowsDevToken else { return }
        try? await client?.signOut(scope: .local)
        setDevToken(devToken)
    }

    func accessToken() async -> AccessTokenState {
        if let devToken = storedDevToken {
            return .valid(devToken)
        }
        guard let client else { return .signedOut }
        do {
            // Si está por vencer, Supabase lo renueva antes de devolverlo.
            return .valid(try await client.session.accessToken)
        } catch {
            // Si el servicio ya no reconoce la sesión, Supabase la borra: ya no hay sesión. Si solo no hubo
            // conexión, la sesión sigue guardada y la llamada va sin token.
            return client.currentSession == nil ? .signedOut : .unavailable
        }
    }

    func signOut() async {
        setDevToken(nil)
        // Solo este teléfono; la sesión se borra aquí aunque Supabase no conteste.
        try? await client?.signOut(scope: .local)
    }

    // MARK: - Privado

    private func configured() throws -> AuthClient {
        guard let client else { throw SignInError.notConfigured }
        return client
    }

    private var storedDevToken: String? {
        lock.lock()
        defer { lock.unlock() }
        return devToken
    }

    private func setDevToken(_ token: String?) {
        lock.lock()
        devToken = token
        lock.unlock()
        if let token {
            Keychain.write(token, account: Self.devTokenAccount)
        } else {
            Keychain.delete(Self.devTokenAccount)
        }
    }

    private static func signInError(_ error: any Error) -> SignInError {
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
            return .cancelled
        }
        if error is CancellationError {
            return .cancelled
        }
        if error is URLError {
            return .offline
        }
        return .failed
    }
}
