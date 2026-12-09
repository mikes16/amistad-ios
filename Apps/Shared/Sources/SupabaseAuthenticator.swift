import AccountFeature
import Auth
import AuthenticationServices
import Foundation
import UIKit

/// El inicio de sesión con Supabase Auth, el mismo proyecto que valida la API. Es el único archivo que
/// importa su SDK (supabase-swift, solo el producto `Auth`).
///
/// Supabase guarda la sesión en el llavero y la renueva sola; aquí se le pide el token vigente antes de
/// cada llamada y, si la API lo rechaza, una renovación a la fuerza (`refresh()`). Sin `SUPABASE_URL` o
/// `SUPABASE_ANON_KEY` no hay proveedores: la app funciona sin sesión y, en compilaciones de desarrollo,
/// se entra con un token `dev:<uuid>` contra una API local.
final class SupabaseAuthenticator: Authenticator, @unchecked Sendable {
    private let client: AuthClient?
    private let allowsDevToken: Bool
    private let lock = NSLock()
    private var devToken: String?

    /// Dónde guarda Supabase la sesión (y el verificador de PKCE, con `-code-verifier`), en el llavero.
    private static let storageKey = "amistad-auth"
    private static let devTokenAccount = "dev-token"
    /// El token que guardaba el paso 1, antes de Supabase. Se borra una vez.
    private static let legacyTokenAccount = "access-token"
    /// Marca en `UserDefaults` de que esta instalación ya limpió el llavero.
    private static let installationMarker = "session-storage-ready"

    /// - Parameters:
    ///   - url: la dirección del proyecto de Supabase (`https://<proyecto>.supabase.co`), o `nil` sin configurar.
    ///   - anonKey: su llave pública.
    ///   - callbackURL: a dónde vuelve la hoja web de Google (`<bundle id>://auth-callback`).
    ///
    /// En el hilo principal: revisa si el teléfono ya se desbloqueó. Lo crea `LiveServices`, al arrancar.
    @MainActor
    init(url: URL?, anonKey: String, callbackURL: URL?, allowsDevToken: Bool) {
        // Antes de leer nada del llavero: lo que quedó de una instalación anterior no es una sesión de esta.
        Self.forgetPreviousInstallation()
        if let url, !anonKey.isEmpty, let callbackURL {
            client = AuthClient(
                url: url.appendingPathComponent("auth/v1"),
                headers: ["Authorization": "Bearer \(anonKey)", "Apikey": anonKey],
                redirectToURL: callbackURL,
                storageKey: Self.storageKey,
                localStorage: KeychainLocalStorage(service: Keychain.service),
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

    /// Las identidades de la cuenta guardada, según Supabase: las de `identities` y las que anota en `app_metadata`
    /// (`providers`, todas las que tiene; `provider`, con la que se creó), que es lo que la API lee del token. No solo
    /// con la que entró esta vez: con Apple entre ellas, borrar la cuenta pide confirmar con Apple. Con un token de
    /// desarrollo, ninguna.
    var linkedProviders: Set<SignInProvider> {
        guard storedDevToken == nil, let user = client?.currentSession?.user else { return [] }
        var names = Set((user.identities ?? []).map(\.provider))
        names.formUnion(user.appMetadata["providers"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        if let provider = user.appMetadata["provider"]?.stringValue {
            names.insert(provider)
        }
        return Set(names.compactMap(SignInProvider.init(rawValue:)))
    }

    var hasSession: Bool {
        currentToken != nil
    }

    var currentToken: String? {
        storedDevToken ?? client?.currentSession?.accessToken
    }

    /// La huella del usuario de Supabase (o del token de desarrollo): estable al renovar el token y al reiniciar,
    /// distinta para otra cuenta, y sin forma de volver al identificador.
    var accountKey: String? {
        if let devToken = storedDevToken {
            return AccountFeature.accountKey(for: "dev:\(devToken)")
        }
        guard let user = client?.currentSession?.user else { return nil }
        return AccountFeature.accountKey(for: user.id.uuidString.lowercased())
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
            // La hoja web del sistema (ASWebAuthenticationSession), con PKCE. Vuelve a `redirectToURL`; la
            // hoja misma recibe esa dirección, así que la app no declara el esquema en su Info.plist.
            // `select_account`: Google deja escoger la cuenta, en vez de entrar con la última que se usó.
            try await client.signInWithOAuth(
                provider: .google,
                queryParams: [(name: "prompt", value: "select_account")]
            )
        } catch {
            throw Self.signInError(error)
        }
        setDevToken(nil)
    }

    func signIn(devToken: String) async throws {
        guard allowsDevToken else { throw SignInError.notConfigured }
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

    func refresh() async -> RefreshResult {
        // Un token de desarrollo no se renueva: si la API lo rechaza, ya no sirve.
        if storedDevToken != nil {
            return .sessionEnded
        }
        guard let client else { return .sessionEnded }
        do {
            // A la fuerza, aunque el token guardado no haya vencido. Si ya hay una renovación en curso,
            // Supabase la comparte.
            return .renewed(try await client.refreshSession().accessToken)
        } catch {
            // Si el servicio dice que la sesión ya no existe, Supabase la borra del llavero. Si solo no
            // hubo conexión o el servicio falló, sigue guardada.
            return client.currentSession == nil ? .sessionEnded : .failed
        }
    }

    func signOut() async {
        setDevToken(nil)
        // Solo este teléfono; la sesión se borra aquí aunque Supabase no conteste.
        try? await client?.signOut(scope: .local)
    }

    // MARK: - Privado

    /// En la primera apertura de una instalación, borra la sesión de Supabase, el token de desarrollo y el
    /// token del paso 1 que hayan quedado en el llavero: el llavero sobrevive a desinstalar la app, y una
    /// instalación nueva empieza sin sesión.
    ///
    /// Solo con los datos protegidos disponibles. Antes del primer desbloqueo desde que el teléfono encendió
    /// (la app puede arrancar en segundo plano), `UserDefaults` se lee vacío: faltaría la marca aunque la
    /// instalación no sea nueva. Y no se puede confiar en que el llavero se niegue a borrar entonces: el
    /// borrado puede funcionar sin descifrar el elemento, y se llevaría una sesión válida. Así que en ese
    /// caso no borra nada ni deja la marca, y lo intenta en la siguiente apertura. Tampoco deja la marca si
    /// algún borrado falló.
    @MainActor
    private static func forgetPreviousInstallation() {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: installationMarker) else { return }
        let accounts = [storageKey, "\(storageKey)-code-verifier", devTokenAccount, legacyTokenAccount]
        let removed = accounts.map { Keychain.delete($0) }
        if removed.allSatisfy({ $0 }) {
            defaults.set(true, forKey: installationMarker)
        }
    }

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
