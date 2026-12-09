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
/// pidieron con otra sesión. Lo que se lanzó para una sesión (el registro del teléfono, la baja que pasó su
/// tope) se cancela al cerrarla y ya no actúa sobre la siguiente.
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
    @ObservationIgnored private let cooldown: Duration
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private weak var device: (any SessionDevice)?
    /// El registro del teléfono que se lanzó al entrar. Salir lo espera, para dar de baja después; cerrar
    /// lo cancela.
    @ObservationIgnored private var deviceSync: Task<Void, Never>?
    /// Un cierre en curso (voluntario, vencido o por borrar la cuenta). Absorbe a los demás.
    @ObservationIgnored private var closing: Task<Void, Never>?
    /// Inicios de sesión en curso. Mientras haya uno, volver al frente no abre nada.
    @ObservationIgnored private var signInsInProgress = 0
    /// La petición de token en curso de esta sesión: la comparten todas las llamadas.
    @ObservationIgnored private var tokenRequest: TokenRequest?
    /// La última renovación forzada: en curso, o cómo terminó y cuándo.
    @ObservationIgnored private var renewal: Renewal?
    /// Numera las peticiones de token y las renovaciones, para que una que termina tarde no toque a otra.
    @ObservationIgnored private var started = 0

    /// Cuántos rechazos esperan una renovación ahora mismo. Lo leen las pruebas.
    @ObservationIgnored private(set) var rejectionsWaiting = 0
    /// Cuántas llamadas esperan la petición de token ahora mismo. Lo leen las pruebas.
    @ObservationIgnored private(set) var credentialsWaiting = 0
    /// Cuántas veces una salida se unió a un cierre que ya estaba en curso. Lo leen las pruebas.
    @ObservationIgnored private(set) var signOutsJoined = 0

    private struct TokenRequest {
        let id: Int
        let generation: Int
        /// Cuándo empezó, más el tope: quien llega después ya no espera.
        let deadline: ContinuousClock.Instant
        let task: Task<AccessTokenState, Never>
    }

    private struct Renewal {
        let id: Int
        /// El token rechazado que se mandó a renovar.
        let token: String
        let generation: Int
        let task: Task<RejectionOutcome, Never>
        /// `nil` mientras está en curso.
        var ending: Ending?
    }

    private enum Ending {
        /// Renovó: el token nuevo, y cuándo.
        case renewed(String, at: ContinuousClock.Instant)
        /// No pudo (falló o pasó el tope), y cuándo.
        case failed(at: ContinuousClock.Instant)
    }

    /// Restaura la sesión que quedó guardada en el teléfono, si hay una.
    ///
    /// - Parameters:
    ///   - timeout: lo más que se espera al servicio por un token o una renovación, y al registro del
    ///     teléfono al salir. Pasado ese tiempo la llamada sigue sin token, o la salida sigue sin la baja.
    ///   - cooldown: el enfriamiento después de una renovación: mientras dura, un rechazo del token que no
    ///     se pudo renovar, o del recién renovado, no pide otra.
    ///   - now: el reloj; las pruebas lo mueven a mano.
    public init(
        authenticator: any Authenticator,
        timeout: Duration = .seconds(8),
        cooldown: Duration = .seconds(30),
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        self.authenticator = authenticator
        self.timeout = timeout
        self.cooldown = cooldown
        self.now = now
        isSignedIn = authenticator.hasSession
    }

    /// El registro del teléfono. Se conecta después de armar las dos piezas: el registro necesita el
    /// cliente de la API, y el cliente necesita el token de esta sesión.
    public func attach(device: any SessionDevice) {
        self.device = device
    }

    public var providers: [SignInProvider] { authenticator.providers }

    /// Las identidades de la cuenta guardada, según el servicio de sesión. Vacío sin sesión.
    public var linkedProviders: Set<SignInProvider> { isSignedIn ? authenticator.linkedProviders : [] }

    /// La llave de la cuenta, mientras hay sesión.
    public var accountKey: String? {
        isSignedIn ? authenticator.accountKey : nil
    }

    public func dismissNotice() {
        notice = nil
    }

    // MARK: - Entrar

    public func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws {
        let name = fullName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        try await signIn(suggestedName: name) { [authenticator] in
            try await authenticator.signInWithApple(identityToken: identityToken, nonce: nonce)
        }
    }

    public func signInWithGoogle() async throws {
        try await signIn(suggestedName: nil) { [authenticator] in
            try await authenticator.signInWithGoogle()
        }
    }

    public func signIn(devToken: String) async throws {
        try await signIn(suggestedName: nil) { [authenticator] in
            try await authenticator.signIn(devToken: devToken)
        }
    }

    public func restoreIfNeeded() {
        // Mientras se entra, la sesión que el servicio acaba de guardar es la de esa entrada: la abre ella.
        guard !isSignedIn, closing == nil, signInsInProgress == 0, authenticator.hasSession else { return }
        open(suggestedName: nil, clearingNotice: false)
    }

    // MARK: - Salir

    public func signOut() async {
        if let closing {
            signOutsJoined += 1
            await closing.value
            // Quien pidió salir no ve «Tu sesión terminó», aunque la sesión ya se estuviera cerrando sola.
            if notice == .expired {
                notice = nil
            }
            return
        }
        guard isSignedIn else { return }
        isSigningOut = true
        let expected = generation
        let sync = deviceSync
        let device = device
        let timeout = timeout
        let task = Task {
            // Primero el teléfono, mientras el token todavía sirve. Con tope: si falla o tarda, se sale igual
            // y lo que quedó colgado se cancela. Si el registro termina después, ya no da de baja: para
            // entonces puede haber entrado otra cuenta, y la baja le quitaría a ella el teléfono.
            await withDeadline(timeout, fallback: ()) { @MainActor in
                await sync?.value
                guard !Task.isCancelled, self.generation == expected else { return }
                await device?.unregisterDevice()
            }
            close(notice: nil)
            await forget()
        }
        closing = task
        await finish(task)
    }

    public func endAfterDeletion(appleAccessRemains: Bool) async {
        guard isSignedIn, closing == nil else { return }
        // La API ya borró el teléfono con la cuenta: no hay baja que hacer.
        close(notice: appleAccessRemains ? .accountDeletedAppleAccessRemains : .accountDeleted)
        let task = Task { await forget() }
        closing = task
        await finish(task)
    }

    // MARK: - Para el cliente de la API

    /// El token para la siguiente llamada.
    ///
    /// Hay una sola petición de token en curso por sesión, y la comparten todas las llamadas. Su tope
    /// (`timeout`) cuenta desde que empezó: quien llega cuando ya lo pasó sigue de inmediato sin token
    /// (`.unavailable`), sin esperar, y la sesión no se toca. Cuando la petición termina, la siguiente
    /// llamada pide una nueva. Si el servicio dice que la sesión ya no existe, se cierra aquí con el aviso.
    public func credential() async -> RequestCredential {
        guard isSignedIn else { return .signedOut }
        let expected = generation
        let request = sharedTokenRequest()
        let remaining = request.deadline - now()
        let state: AccessTokenState
        if remaining > .zero {
            let task = request.task
            credentialsWaiting += 1
            state = await withDeadline(remaining, fallback: .unavailable) { await task.value }
            credentialsWaiting -= 1
        } else {
            state = .unavailable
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
    /// 1. Si hay una renovación en curso para este token, se comparte.
    /// 2. Si la última renovación terminó bien (de este token a uno nuevo), un rechazo tardío de este token
    ///    se repite con el nuevo (`retry`), sin límite de tiempo. Un rechazo del token recién renovado,
    ///    dentro del enfriamiento (`cooldown`), falla sin pedir otra renovación (`unverified`): el token
    ///    nuevo tampoco pasó.
    /// 3. Si la última renovación de este token terminó mal (falló o pasó el tope), dentro del enfriamiento
    ///    falla sin volver a pedir. Pasado el enfriamiento, el siguiente rechazo del token vigente lo
    ///    intenta de nuevo.
    /// 4. Si es el vigente, se le pide al servicio una renovación de verdad, con tope de `timeout`:
    ///    renovada, la llamada se repite una vez con el token nuevo (`retry`); si el servicio dice que la
    ///    sesión ya no existe, se cierra con el aviso, una sola vez (`sessionEnded`); si no se pudo renovar,
    ///    la llamada falla y la sesión sigue (`unverified`). Una renovación que devuelve el mismo token que
    ///    se rechazó no renovó: cuenta como fallida, con su enfriamiento.
    /// 5. Un token que no es el vigente ni el de la última renovación: la llamada falla (`unverified`), sin
    ///    repetirla con el vigente. Solo se sabe el token, no de quién era: la llamada pudo salir con otra
    ///    cuenta (salir y entrar con otra mientras iba en camino), y repetirla con el token de ahora la
    ///    haría a nombre de quien no la pidió.
    ///
    /// Mientras se sale no se renueva nada: la llamada falla y la salida sigue.
    public func tokenRejected(_ token: String) async -> RejectionOutcome {
        guard isSignedIn, closing == nil else { return .unverified }
        if let renewal, renewal.generation == generation {
            switch renewal.ending {
            case nil:
                if renewal.token == token {
                    return await wait(for: renewal.task)
                }
            case .renewed(let renewed, let at)?:
                if renewal.token == token {
                    return .retry(renewed)
                }
                if renewed == token, now() < at + cooldown {
                    return .unverified
                }
            case .failed(let at)?:
                if renewal.token == token, now() < at + cooldown {
                    return .unverified
                }
            }
        }
        guard authenticator.currentToken == token else { return .unverified }
        return await renew(token)
    }

    // MARK: - Privado

    /// Entra con el servicio y abre la sesión. Si hay un cierre en curso, primero lo espera.
    private func signIn(suggestedName: String?, with signIn: () async throws -> Void) async throws {
        signInsInProgress += 1
        defer { signInsInProgress -= 1 }
        await closing?.value
        try await signIn()
        open(suggestedName: suggestedName, clearingNotice: true)
    }

    private func open(suggestedName: String?, clearingNotice: Bool) {
        self.suggestedName = suggestedName
        if clearingNotice {
            notice = nil
        }
        renewal = nil
        tokenRequest = nil
        generation += 1
        isSignedIn = true
        // El registro va en segundo plano: no retrasa el fin del inicio de sesión. Salir lo espera. Uno
        // anterior que siga en camino era de otra sesión.
        deviceSync?.cancel()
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
        tokenRequest = nil
        // Un registro de esta sesión que siga en camino ya no debe llegar: para entonces puede haber otra.
        deviceSync?.cancel()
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

    /// La petición de token en curso de esta sesión, o una nueva si no hay.
    private func sharedTokenRequest() -> TokenRequest {
        if let tokenRequest, tokenRequest.generation == generation {
            return tokenRequest
        }
        started += 1
        let id = started
        let authenticator = authenticator
        let task = Task {
            let state = await authenticator.accessToken()
            // Terminó: la siguiente llamada pide otra.
            if self.tokenRequest?.id == id {
                self.tokenRequest = nil
            }
            return state
        }
        let request = TokenRequest(id: id, generation: generation, deadline: now() + timeout, task: task)
        tokenRequest = request
        return request
    }

    /// Le pide al servicio una renovación forzada de este token (el vigente) y la deja para que la
    /// compartan los rechazos que lleguen mientras tanto.
    private func renew(_ token: String) async -> RejectionOutcome {
        started += 1
        let id = started
        let expected = generation
        let authenticator = authenticator
        let timeout = timeout
        let task = Task {
            let result = await withDeadline(timeout, fallback: RefreshResult.failed) {
                await authenticator.refresh()
            }
            return await self.settle(result, renewal: id, of: token, generation: expected)
        }
        renewal = Renewal(id: id, token: token, generation: expected, task: task)
        return await wait(for: task)
    }

    private func settle(
        _ result: RefreshResult,
        renewal id: Int,
        of rejected: String,
        generation expected: Int
    ) async -> RejectionOutcome {
        guard isSignedIn, generation == expected, closing == nil else { return .unverified }
        switch result {
        case .renewed(let token) where token == rejected:
            // Devolvió el mismo token que se rechazó: no renovó. Si contara como renovada, cada rechazo de
            // ese token se repetiría con él mismo, sin enfriamiento ni otra renovación, para siempre.
            end(renewal: id, as: .failed(at: now()))
            return .unverified
        case .renewed(let token):
            end(renewal: id, as: .renewed(token, at: now()))
            return .retry(token)
        case .failed:
            end(renewal: id, as: .failed(at: now()))
            return .unverified
        case .sessionEnded:
            return await expire(generation: expected) ? .sessionEnded : .unverified
        }
    }

    /// Anota cómo terminó la renovación, si sigue siendo la última.
    private func end(renewal id: Int, as ending: Ending) {
        guard renewal?.id == id else { return }
        renewal?.ending = ending
    }

    private func wait(for task: Task<RejectionOutcome, Never>) async -> RejectionOutcome {
        rejectionsWaiting += 1
        defer { rejectionsWaiting -= 1 }
        return await task.value
    }
}
