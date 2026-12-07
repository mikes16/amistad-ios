import AmistadCore
import Foundation
import Observation

/// La sesión de la persona: la única de la app.
///
/// Entra y sale con el `Authenticator` (Supabase Auth en la app) y cuida el orden con el registro del
/// teléfono: al entrar lo registra (en segundo plano) y al salir lo da de baja primero, mientras el token
/// todavía sirve. Las funcionalidades la ven como `SessionStatus`, las pantallas de Cuenta como
/// `AccountSession`, y el cliente de la API le pide el token con `AccountFeature.tokenProvider(for:)`.
///
/// **La API nunca destruye la sesión; solo el servicio de inicio de sesión decide si existe.** La API
/// contesta `unauthenticated` también cuando ella no pudo verificar el token, así que un rechazo solo lleva
/// a pedirle al servicio una renovación (ver `tokenRejected(_:)`). La sesión se cierra sola únicamente si el
/// servicio dice que ya no existe, una vez, y deja un aviso (`notice`) que la app muestra una vez.
///
/// Cada entrada y cada salida cambian `generation`: los view models la usan para descartar respuestas que
/// pidieron con otra sesión.
@MainActor
@Observable
public final class UserSession: AccountSession {
    public private(set) var isSignedIn: Bool
    public private(set) var generation = 0
    public private(set) var isSigningOut = false
    public private(set) var notice: SessionNotice?
    public private(set) var suggestedName: String?

    @ObservationIgnored private let authenticator: any Authenticator
    @ObservationIgnored private let timeout: Duration
    @ObservationIgnored private weak var device: (any SessionDevice)?
    /// El registro del teléfono que se lanzó al entrar. Salir lo espera, para dar de baja después.
    @ObservationIgnored private var deviceSync: Task<Void, Never>?
    /// Un cierre en curso (voluntario, vencido o por borrar la cuenta). Absorbe a los demás.
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// La última renovación forzada, para que los rechazos del mismo token la compartan.
    @ObservationIgnored private var renewal: Renewal?
    /// Cuántos rechazos esperan una renovación ahora mismo. Lo leen las pruebas.
    @ObservationIgnored private(set) var rejectionsWaiting = 0

    private struct Renewal {
        let token: String
        let generation: Int
        let task: Task<RejectionOutcome, Never>
    }

    /// Restaura la sesión que quedó guardada en el teléfono, si hay una.
    ///
    /// - Parameter timeout: lo más que se espera al servicio por un token o una renovación, y al registro
    ///   del teléfono al salir. Pasado ese tiempo la llamada sigue sin token, o la salida sigue sin la baja.
    public init(authenticator: any Authenticator, timeout: Duration = .seconds(8)) {
        self.authenticator = authenticator
        self.timeout = timeout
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

    // MARK: - Entrar

    public func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws {
        await closing?.value
        try await authenticator.signInWithApple(identityToken: identityToken, nonce: nonce)
        let name = fullName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        open(suggestedName: name, clearingNotice: true)
    }

    public func signInWithGoogle() async throws {
        await closing?.value
        try await authenticator.signInWithGoogle()
        open(suggestedName: nil, clearingNotice: true)
    }

    public func signIn(devToken: String) async throws {
        await closing?.value
        try await authenticator.signIn(devToken: devToken)
        open(suggestedName: nil, clearingNotice: true)
    }

    public func restoreIfNeeded() {
        guard !isSignedIn, closing == nil, authenticator.hasSession else { return }
        open(suggestedName: nil, clearingNotice: false)
    }

    // MARK: - Salir

    public func signOut() async {
        if let closing {
            await closing.value
            // Quien pidió salir no ve «Tu sesión terminó», aunque la sesión ya se estuviera cerrando sola.
            if notice == .expired {
                notice = nil
            }
            return
        }
        guard isSignedIn else { return }
        isSigningOut = true
        let sync = deviceSync
        let device = device
        let timeout = timeout
        let task = Task {
            // Primero el teléfono, mientras el token todavía sirve. Con tope: si falla o tarda, se sale igual.
            await withDeadline(timeout, fallback: ()) { @MainActor in
                await sync?.value
                await device?.unregisterDevice()
            }
            close(notice: nil)
            await forget()
        }
        closing = task
        await finish(task)
    }

    public func endAfterDeletion() async {
        guard isSignedIn, closing == nil else { return }
        // La API ya borró el teléfono con la cuenta: no hay baja que hacer.
        close(notice: .accountDeleted)
        let task = Task { await forget() }
        closing = task
        await finish(task)
    }

    // MARK: - Para el cliente de la API

    /// El token para la siguiente llamada.
    ///
    /// Si el servicio tarda más de `timeout`, la llamada sigue sin token (`.unavailable`) y la sesión no se
    /// toca. Si el servicio dice que la sesión ya no existe, se cierra aquí con el aviso.
    public func credential() async -> RequestCredential {
        guard isSignedIn else { return .signedOut }
        let expected = generation
        let authenticator = authenticator
        let state = await withDeadline(timeout, fallback: AccessTokenState.unavailable) {
            await authenticator.accessToken()
        }
        guard isSignedIn else { return .signedOut }
        guard generation == expected else { return .unavailable }
        switch state {
        case .valid(let token):
            return .token(token)
        case .unavailable:
            return .unavailable
        case .signedOut:
            await expire(generation: expected)
            return isSignedIn ? .unavailable : .signedOut
        }
    }

    /// La API contestó `unauthenticated` a una llamada con este token.
    ///
    /// 1. Si ya no es el vigente, se ignora: la llamada falla sin tocar la sesión (`unverified`).
    /// 2. Si es el vigente, se le pide al servicio una renovación de verdad, con tope de `timeout`:
    ///    renovada, la llamada se repite una vez con el token nuevo (`retry`); si el servicio dice que la
    ///    sesión ya no existe, se cierra con el aviso, una sola vez (`sessionEnded`); si no se pudo renovar,
    ///    la llamada falla y la sesión sigue (`unverified`).
    /// 3. Los rechazos del mismo token comparten una sola renovación, también los que llegan cuando ya
    ///    terminó.
    ///
    /// Mientras se sale no se renueva nada: la llamada falla y la salida sigue.
    public func tokenRejected(_ token: String) async -> RejectionOutcome {
        guard isSignedIn, closing == nil else { return .unverified }
        let expected = generation
        if let renewal, renewal.token == token, renewal.generation == expected {
            return await wait(for: renewal.task)
        }
        guard authenticator.currentToken == token else { return .unverified }
        let authenticator = authenticator
        let timeout = timeout
        let task = Task {
            let result = await withDeadline(timeout, fallback: RefreshResult.failed) {
                await authenticator.refresh()
            }
            return await self.settle(result, generation: expected)
        }
        renewal = Renewal(token: token, generation: expected, task: task)
        return await wait(for: task)
    }

    // MARK: - Privado

    private func open(suggestedName: String?, clearingNotice: Bool) {
        self.suggestedName = suggestedName
        if clearingNotice {
            notice = nil
        }
        renewal = nil
        generation += 1
        isSignedIn = true
        // El registro va en segundo plano: no retrasa el fin del inicio de sesión. Salir lo espera.
        let device = device
        deviceSync = Task { await device?.syncDevice() }
    }

    /// La sesión deja de existir aquí: cambia la generación y nadie más la usa.
    private func close(notice: SessionNotice?) {
        generation += 1
        isSignedIn = false
        isSigningOut = false
        suggestedName = nil
        renewal = nil
        deviceSync = nil
        if let notice {
            self.notice = notice
        }
    }

    /// El servicio olvida la sesión de este teléfono. Supabase la borra antes de avisar a su servidor, así
    /// que el tope solo corta la espera de ese aviso.
    private func forget() async {
        let authenticator = authenticator
        await withDeadline(timeout, fallback: ()) {
            await authenticator.signOut()
        }
    }

    /// Espera el cierre en curso y lo suelta. Quien lo empieza lo deja en `closing` antes, sin pausa de por
    /// medio: un cierre que llegue mientras tanto lo encuentra y lo espera.
    private func finish(_ task: Task<Void, Never>) async {
        await task.value
        if closing == task {
            closing = nil
        }
    }

    /// El servicio dijo que la sesión ya no existe: se cierra con el aviso, una sola vez. `false` si ya no
    /// era esa sesión o ya se estaba cerrando.
    @discardableResult
    private func expire(generation expected: Int) async -> Bool {
        guard isSignedIn, generation == expected, closing == nil else { return false }
        close(notice: .expired)
        let task = Task { await forget() }
        closing = task
        await finish(task)
        return true
    }

    private func settle(_ result: RefreshResult, generation expected: Int) async -> RejectionOutcome {
        guard isSignedIn, generation == expected, closing == nil else { return .unverified }
        switch result {
        case .renewed(let token):
            return .retry(token)
        case .failed:
            return .unverified
        case .sessionEnded:
            return await expire(generation: expected) ? .sessionEnded : .unverified
        }
    }

    private func wait(for task: Task<RejectionOutcome, Never>) async -> RejectionOutcome {
        rejectionsWaiting += 1
        defer { rejectionsWaiting -= 1 }
        return await task.value
    }
}
