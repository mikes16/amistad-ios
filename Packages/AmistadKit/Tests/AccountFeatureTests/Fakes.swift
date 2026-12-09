import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AccountFeature

/// Lo que pasó, en orden, entre el servicio de inicio de sesión y el registro del teléfono.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    func append(_ event: String) {
        lock.lock()
        recorded.append(event)
        lock.unlock()
    }

    var events: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func count(_ event: String) -> Int {
        events.filter { $0 == event }.count
    }
}

/// Un servicio de inicio de sesión en memoria. Cada entrada, y cada renovación, emite un token nuevo
/// (`token-1`, `token-2`…).
///
/// Con `tokenGate`, `refreshGate` o `signOutGate`, `accessToken()`, `refresh()` o `signOut()` esperan a que
/// la prueba conteste. Con `signInGate`, entrar con Google guarda la sesión y luego espera, como cuando el
/// servicio ya la guardó pero la entrada todavía no termina.
///
/// Como Supabase, una renovación que termina cuando la sesión ya cambió (se salió, o se entró con otra) no
/// se guarda.
final class FakeAuthenticator: Authenticator, @unchecked Sendable {
    let log: EventLog
    let providers: [SignInProvider]
    private let tokenGate: Gate<AccessTokenState>?
    private let refreshGate: Gate<RefreshResult>?
    private let signOutGate: Gate<Void>?
    private let signInGate: Gate<Void>?
    private let lock = NSLock()
    private var token: String?
    private var issued = 0
    /// Cambia cada vez que se guarda o se borra una sesión.
    private var epoch = 0
    private var error: SignInError?
    private var state: AccessTokenState?
    private var refreshResult: RefreshResult?
    private var devTokens = true
    private var account = "usuario-a"
    private var linked = AccountIdentities(providers: [.google])

    init(
        log: EventLog = EventLog(),
        token: String? = nil,
        providers: [SignInProvider] = [.apple, .google],
        tokenGate: Gate<AccessTokenState>? = nil,
        refreshGate: Gate<RefreshResult>? = nil,
        signOutGate: Gate<Void>? = nil,
        signInGate: Gate<Void>? = nil
    ) {
        self.log = log
        self.token = token
        self.providers = providers
        self.tokenGate = tokenGate
        self.refreshGate = refreshGate
        self.signOutGate = signOutGate
        self.signInGate = signInGate
    }

    /// Desde ahora entrar con Apple o Google falla con esto.
    func failSignIn(with error: SignInError?) {
        locked { self.error = error }
    }

    /// Lo que contesta `accessToken()`; `nil`: el token guardado. `.signedOut` borra la sesión, como Supabase.
    func answerTokens(with state: AccessTokenState?) {
        locked { self.state = state }
    }

    /// Lo que contesta `refresh()`; `nil`: un token nuevo.
    func answerRefresh(with result: RefreshResult?) {
        locked { refreshResult = result }
    }

    /// Si se permite entrar con un token de desarrollo.
    func allowDevTokens(_ allowed: Bool) {
        locked { devTokens = allowed }
    }

    /// Otro token, como si Supabase lo hubiera renovado por su cuenta.
    func rotate(to token: String) {
        locked { self.token = token }
    }

    var hasSession: Bool { locked { token != nil } }
    var currentToken: String? { locked { token } }
    /// La cuenta de la sesión guardada: la misma aunque el token se renueve.
    var accountKey: String? { locked { token == nil ? nil : AccountFeature.accountKey(for: account) } }

    /// Otra cuenta (lo que guarda Supabase al entrar con otra).
    func use(account: String) {
        locked { self.account = account }
    }

    /// Las identidades de la cuenta guardada (lo que Supabase sabe de ella).
    func link(_ identities: AccountIdentities) {
        locked { linked = identities }
    }

    var identities: AccountIdentities { locked { token == nil ? .none : linked } }

    func signInWithApple(identityToken: String, nonce: String) async throws {
        log.append("auth.apple(\(identityToken), \(nonce))")
        try locked {
            if let error { throw error }
            store(nextToken())
        }
    }

    func signInWithGoogle() async throws {
        log.append("auth.google")
        try locked {
            if let error { throw error }
            store(nextToken())
        }
        if let signInGate {
            try? await signInGate.wait()
        }
    }

    func signIn(devToken: String) async throws {
        log.append("auth.dev(\(devToken))")
        try locked {
            guard devTokens else { throw SignInError.notConfigured }
            store(devToken)
        }
    }

    func accessToken() async -> AccessTokenState {
        log.append("auth.token")
        if let tokenGate {
            return (try? await tokenGate.wait()) ?? .unavailable
        }
        return locked {
            if let state {
                if state == .signedOut { store(nil) }
                return state
            }
            return token.map(AccessTokenState.valid) ?? .signedOut
        }
    }

    func refresh() async -> RefreshResult {
        log.append("auth.refresh")
        let startedAt = locked { epoch }
        let answered: RefreshResult?
        if let refreshGate {
            answered = (try? await refreshGate.wait()) ?? .failed
        } else {
            answered = locked { refreshResult }
        }
        return locked {
            guard epoch == startedAt else {
                // La sesión cambió mientras tanto: Supabase no guarda lo renovado. Sin sesión guardada,
                // `SupabaseAuthenticator` lo lee como sesión terminada.
                return token == nil ? .sessionEnded : .failed
            }
            switch answered {
            case nil:
                let renewed = nextToken()
                token = renewed
                return .renewed(renewed)
            case .renewed(let renewed)?:
                token = renewed
                return .renewed(renewed)
            case .sessionEnded?:
                // Supabase borra la sesión que el servicio ya no reconoce.
                store(nil)
                return .sessionEnded
            case .failed?:
                return .failed
            }
        }
    }

    func signOut() async {
        log.append("auth.signOut")
        locked { store(nil) }
        if let signOutGate {
            try? await signOutGate.wait()
        }
    }

    /// Dentro del candado: guarda otra sesión, o ninguna.
    private func store(_ token: String?) {
        self.token = token
        epoch += 1
    }

    /// Dentro del candado.
    private func nextToken() -> String {
        issued += 1
        return "token-\(issued)"
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }
}

/// El registro del teléfono: anota cada llamada y si en ese momento había sesión. `unregisterWork` es lo
/// que hace además la baja (esperar, llamar a la API).
@MainActor
final class RecordingDevice: SessionDevice {
    let log: EventLog
    weak var session: UserSession?
    var syncWork: (@MainActor () async -> Void)?
    var unregisterWork: (@MainActor () async -> Void)?

    init(log: EventLog) {
        self.log = log
    }

    func syncDevice() async {
        log.append("device.sync(signedIn: \(session?.isSignedIn ?? false))")
        await syncWork?()
    }

    func unregisterDevice() async {
        log.append("device.unregister(signedIn: \(session?.isSignedIn ?? false))")
        await unregisterWork?()
        log.append("device.unregistered")
    }
}

/// Un reloj que solo avanza cuando la prueba lo mueve.
@MainActor
final class ManualClock {
    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero

    var now: ContinuousClock.Instant { start + elapsed }

    func advance(by duration: Duration) {
        elapsed += duration
    }
}

/// Espera, cediendo el turno, a que se cumpla la condición. Falla la prueba si tarda más de 5 segundos.
@MainActor
func eventually(
    _ condition: @MainActor () -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        if ContinuousClock.now > deadline {
            Issue.record("La condición no se cumplió a tiempo", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(2))
    }
}

/// Lo que contesta la API.
enum Reply {
    static let unauthenticated = Data(#"{"errors":[{"message":"Inicia sesión.","extensions":{"code":"unauthenticated"}}]}"#.utf8)
    /// HTTP 503: la API no pudo comprobar el token (el servicio de inicio de sesión no le dio sus llaves).
    static let authUnavailable = Data(#"{"errors":[{"message":"No se pudo verificar.","extensions":{"code":"auth_unavailable"}}]}"#.utf8)

    /// Una respuesta de ejemplo de `Responses/`, tal como la manda la API.
    static func sample(_ name: String) throws -> Data {
        try Data(contentsOf: #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses")))
    }
}

/// Una cuenta cuyas respuestas suelta la prueba, para cambiar de sesión mientras una va en camino.
final class GatedAccountRepository: AccountRepository {
    let meAnswers = Gate<Me>()
    let updateAnswers = Gate<Me>()
    let deleteAnswers = Gate<AccountDeletion>()
    let checkAnswers = Gate<DeletionCheck>()

    func me() async throws -> Me {
        try await meAnswers.wait()
    }

    func updateMe(_ changes: ProfileChanges) async throws -> Me {
        try await updateAnswers.wait()
    }

    func deleteMe(appleAuthorizationCode: AppleAuthorizationCode?) async throws -> AccountDeletion {
        try await deleteAnswers.wait()
    }

    func deletionCheck() async throws -> DeletionCheck {
        try await checkAnswers.wait()
    }
}

/// Un token de identidad de Apple de prueba: un JWT sin firma con el `nonce` dado.
func identityToken(nonce: String?) -> String {
    func base64URL(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    var claims = #""iss":"https://appleid.apple.com","sub":"001234.abc""#
    if let nonce {
        claims += #","nonce":"\#(nonce)""#
    }
    return [base64URL(#"{"alg":"RS256","kid":"k"}"#), base64URL("{\(claims)}"), "firma"].joined(separator: ".")
}

extension Me {
    /// Una cuenta recién creada: sin nombre ni datos de contacto.
    static let nameless = Me(
        personId: "p_2",
        name: "",
        email: "nuevo@example.org",
        phone: nil
    )

    /// Alguien sin acceso de servidor.
    static let notStaff = Me(
        personId: "p_3",
        name: "Luis Pérez",
        email: "luis@example.org",
        phone: "8441234567"
    )
}

/// La confirmación con Apple, sin Apple: contesta en orden lo que se le dio (y después, que la persona cerró la hoja) y
/// cuenta cuántas veces se le pidió.
@MainActor
final class FakeAppleConfirmation: AppleReauthorizing {
    private var answers: [AppleReauthorization]
    private(set) var requests = 0
    /// Lo que pasa mientras la hoja de Apple está abierta (p. ej. otra cuenta entra).
    var whileConfirming: (@MainActor () -> Void)?

    init(_ answers: AppleReauthorization...) {
        self.answers = answers
    }

    func confirm() async -> AppleReauthorization {
        requests += 1
        whileConfirming?()
        return answers.isEmpty ? .cancelled : answers.removeFirst()
    }
}

/// La confirmación con Apple con la hoja abierta hasta que la prueba contesta.
@MainActor
final class HeldAppleConfirmation: AppleReauthorizing {
    let answers = Gate<AppleReauthorization>()
    private(set) var requests = 0

    func confirm() async -> AppleReauthorization {
        requests += 1
        return (try? await answers.wait()) ?? .cancelled
    }
}
