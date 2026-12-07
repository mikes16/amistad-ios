import AmistadCore
import Foundation
import Observation

/// La sesión de la persona: la única de la app.
///
/// Entra y sale con el `Authenticator` (Supabase Auth en la app) y cuida el orden con el registro del
/// teléfono: al entrar lo registra y al salir lo da de baja primero, mientras el token todavía sirve.
/// Las funcionalidades la ven como `SessionStatus`, las pantallas de Cuenta como `AccountSession`, y el
/// cliente de la API le pide el token con `AccountFeature.tokenProvider(for:)`.
///
/// Si la API rechaza el token vigente, o el servicio ya no lo renueva, la sesión se cierra aquí, sin
/// reintentar, y deja un aviso (`notice`) que la app muestra una vez.
@MainActor
@Observable
public final class UserSession: AccountSession {
    public private(set) var isSignedIn: Bool
    public private(set) var notice: SessionNotice?
    public private(set) var suggestedName: String?

    @ObservationIgnored private let authenticator: any Authenticator
    @ObservationIgnored private weak var device: (any SessionDevice)?

    /// Restaura la sesión que quedó guardada en el teléfono, si hay una.
    public init(authenticator: any Authenticator) {
        self.authenticator = authenticator
        isSignedIn = authenticator.hasSession
    }

    /// El registro del teléfono. Se conecta después de armar las dos piezas: el registro necesita el
    /// cliente de la API, y el cliente necesita el token de esta sesión.
    public func attach(device: any SessionDevice) {
        self.device = device
    }

    public var providers: [SignInProvider] { authenticator.providers }

    public func dismissNotice() {
        notice = nil
    }

    public func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws {
        try await authenticator.signInWithApple(identityToken: identityToken, nonce: nonce)
        suggestedName = fullName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        await didSignIn()
    }

    public func signInWithGoogle() async throws {
        try await authenticator.signInWithGoogle()
        suggestedName = nil
        await didSignIn()
    }

    public func signIn(devToken: String) async {
        await authenticator.signIn(devToken: devToken)
        suggestedName = nil
        await didSignIn()
    }

    public func signOut() async {
        guard isSignedIn else { return }
        // Primero el teléfono, mientras el token todavía sirve.
        await device?.unregisterDevice()
        isSignedIn = false
        suggestedName = nil
        await authenticator.signOut()
    }

    public func endAfterDeletion() async {
        guard isSignedIn else { return }
        isSignedIn = false
        suggestedName = nil
        notice = .accountDeleted
        await authenticator.signOut()
    }

    // MARK: - Para el cliente de la API

    /// Un token vigente, o `nil` si no hay sesión o ahora no se pudo renovar.
    public func accessToken() async -> String? {
        guard isSignedIn else { return nil }
        switch await authenticator.accessToken() {
        case .valid(let token):
            return token
        case .unavailable:
            return nil
        case .signedOut:
            await expire()
            return nil
        }
    }

    /// La API contestó `unauthenticated` a una llamada con este token. Si es el vigente, la sesión terminó.
    /// Si ya cambió (se renovó o se entró de nuevo), el rechazo es de uno viejo y no pasa nada.
    public func tokenRejected(_ token: String) async {
        guard isSignedIn, authenticator.currentToken == token else { return }
        await expire()
    }

    // MARK: - Privado

    private func didSignIn() async {
        notice = nil
        isSignedIn = true
        await device?.syncDevice()
    }

    /// Cierra la sesión una sola vez, aunque varias llamadas la vean vencer a la vez. El teléfono no se da
    /// de baja: el token ya no sirve para eso.
    private func expire() async {
        guard isSignedIn else { return }
        isSignedIn = false
        suggestedName = nil
        notice = .expired
        await authenticator.signOut()
    }
}
