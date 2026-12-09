import AmistadCore
import Foundation
import Observation

/// Entrar a la cuenta: «Iniciar sesión con Apple», Google y, en compilaciones de desarrollo, un token
/// `dev:<uuid>` contra una API local que tenga `AUTH_DEV_TOKENS=true`.
///
/// La hoja de Apple la abre la vista con el botón del sistema; este view model le da el nonce antes
/// (`prepareApple()`) y recibe lo que Apple entregó (`finishApple(_:)`). Así no importa AuthenticationServices.
@MainActor
@Observable
public final class SignInViewModel {
    /// En qué va.
    public enum Status: Equatable, Sendable {
        case idle
        /// Entrando con un proveedor; `nil` con el token de desarrollo.
        case working(SignInProvider?)
        case failed(String)
    }

    public private(set) var status: Status = .idle
    /// Ya entró: la hoja se cierra.
    public private(set) var didSignIn = false
    /// Lo que se escribe en el campo del token de desarrollo.
    public var token = ""
    /// Si se ofrece entrar con un token de desarrollo. La app lo enciende solo en compilaciones de desarrollo.
    public let allowsDevToken: Bool

    private let session: any AccountSession
    private let nonces: any AppleNonceProviding
    private var pendingNonce: AppleNonce?

    private let legalLinks: @MainActor () -> LegalLinks

    /// - Parameter legal: el aviso de privacidad y los términos, que se ven junto a los botones para entrar.
    public init(
        session: any AccountSession,
        nonces: any AppleNonceProviding,
        allowsDevToken: Bool,
        legal: @escaping @MainActor () -> LegalLinks = { .none }
    ) {
        self.session = session
        self.nonces = nonces
        self.allowsDevToken = allowsDevToken
        legalLinks = legal
    }

    /// El aviso de privacidad y los términos.
    public var legal: LegalLinks { legalLinks() }

    public var offersApple: Bool { session.providers.contains(.apple) }
    public var offersGoogle: Bool { session.providers.contains(.google) }

    /// Sin Supabase configurado no hay botones: en desarrollo se explica qué falta; en la tienda, que llega pronto.
    public var configurationNotice: String? {
        guard session.providers.isEmpty else { return nil }
        if allowsDevToken {
            return "Falta configurar el inicio de sesión: pon SUPABASE_URL y SUPABASE_ANON_KEY en project.yml (ver el README, «Sesión»). Mientras, entra con un token de desarrollo."
        }
        return "El inicio de sesión estará disponible en la próxima versión."
    }

    public var isWorking: Bool {
        if case .working = status { return true }
        return false
    }

    public var errorMessage: String? {
        if case .failed(let message) = status { return message }
        return nil
    }

    /// «Entrar» con el token de desarrollo se habilita con algo escrito, si esta compilación lo permite.
    public var canSubmitDevToken: Bool { allowsDevToken && !trimmedToken.isEmpty && !isWorking }

    // MARK: - Apple

    /// Justo antes de abrir la hoja de Apple: guarda un nonce nuevo y devuelve su huella, que va en la solicitud.
    public func prepareApple() -> String {
        let nonce = nonces.make()
        pendingNonce = nonce
        status = .idle
        return nonce.hashed
    }

    /// Lo que entregó la hoja de Apple.
    public func finishApple(_ result: AppleSignInResult) async {
        let nonce = pendingNonce
        pendingNonce = nil
        switch result {
        case .cancelled:
            status = .idle
        case .failed:
            status = .failed(Self.genericFailure)
        case .credential(let identityToken, let fullName):
            guard let identityToken, let nonce, nonces.matches(identityToken: identityToken, nonce: nonce) else {
                status = .failed(Self.message(for: SignInError.invalidCredential))
                return
            }
            await run(.apple) {
                try await self.session.signInWithApple(identityToken: identityToken, nonce: nonce.raw, fullName: fullName)
            }
        }
    }

    // MARK: - Google

    public func signInWithGoogle() async {
        guard !isWorking else { return }
        await run(.google) {
            try await self.session.signInWithGoogle()
        }
    }

    // MARK: - Desarrollo

    /// Solo si esta compilación lo permite: si no, no hace nada aunque la vista lo llame.
    public func submitDevToken() async {
        guard allowsDevToken, canSubmitDevToken else { return }
        let token = trimmedToken
        await run(nil) {
            try await self.session.signIn(devToken: token)
        }
    }

    // MARK: - Privado

    private func run(_ provider: SignInProvider?, _ work: () async throws -> Void) async {
        status = .working(provider)
        do {
            try await work()
            status = .idle
            didSignIn = true
        } catch SignInError.cancelled {
            status = .idle
        } catch {
            status = .failed(Self.message(for: error))
        }
    }

    private var trimmedToken: String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let genericFailure = "No pudimos iniciar sesión. Inténtalo de nuevo."

    static func message(for error: any Error) -> String {
        switch error as? SignInError {
        case .offline:
            return AppError(.offline).message
        case .notConfigured:
            return "El inicio de sesión no está configurado en esta versión."
        case .invalidCredential:
            return "No pudimos confirmar tu cuenta de Apple. Inténtalo de nuevo."
        case .cancelled, .failed, nil:
            return genericFailure
        }
    }
}

/// Lo que entregó la hoja de «Iniciar sesión con Apple», ya sin tipos de AuthenticationServices.
public enum AppleSignInResult: Sendable {
    /// Apple confirmó la cuenta. El nombre solo llega la primera vez que la persona entra con esta app.
    case credential(identityToken: String?, fullName: String?)
    /// La persona cerró la hoja.
    case cancelled
    case failed
}
