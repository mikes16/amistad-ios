import AmistadCore
import Foundation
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

/// Un servicio de inicio de sesión en memoria. Cada entrada emite un token nuevo (`token-1`, `token-2`…).
final class FakeAuthenticator: Authenticator, @unchecked Sendable {
    let log: EventLog
    let providers: [SignInProvider]
    private let lock = NSLock()
    private var token: String?
    private var issued = 0
    private var error: SignInError?
    private var state: AccessTokenState?

    init(log: EventLog = EventLog(), token: String? = nil, providers: [SignInProvider] = [.apple, .google]) {
        self.log = log
        self.token = token
        self.providers = providers
    }

    /// Desde ahora entrar con Apple o Google falla con esto.
    func failSignIn(with error: SignInError?) {
        locked { self.error = error }
    }

    /// Lo que contesta `accessToken()`; `nil`: el token guardado.
    func answerTokens(with state: AccessTokenState?) {
        locked { self.state = state }
    }

    var hasSession: Bool { locked { token != nil } }
    var currentToken: String? { locked { token } }

    func signInWithApple(identityToken: String, nonce: String) async throws {
        log.append("auth.apple(\(identityToken), \(nonce))")
        try issue()
    }

    func signInWithGoogle() async throws {
        log.append("auth.google")
        try issue()
    }

    func signIn(devToken: String) async {
        log.append("auth.dev(\(devToken))")
        locked { token = devToken }
    }

    func accessToken() async -> AccessTokenState {
        log.append("auth.token")
        return locked { state ?? token.map(AccessTokenState.valid) ?? .signedOut }
    }

    func signOut() async {
        log.append("auth.signOut")
        locked { token = nil }
    }

    private func issue() throws {
        try locked {
            if let error { throw error }
            issued += 1
            token = "token-\(issued)"
        }
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }
}

/// El registro del teléfono: anota cada llamada y si en ese momento había sesión.
@MainActor
final class RecordingDevice: SessionDevice {
    let log: EventLog
    weak var session: UserSession?

    init(log: EventLog) {
        self.log = log
    }

    func syncDevice() async {
        log.append("device.sync(signedIn: \(session?.isSignedIn ?? false))")
    }

    func unregisterDevice() async {
        log.append("device.unregister(signedIn: \(session?.isSignedIn ?? false))")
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
        phone: nil,
        language: .es,
        hasStaffAccess: false,
        hasPanelAccess: false
    )

    /// Alguien sin acceso de servidor.
    static let notStaff = Me(
        personId: "p_3",
        name: "Luis Pérez",
        email: "luis@example.org",
        phone: "8441234567",
        language: .es,
        hasStaffAccess: false,
        hasPanelAccess: false
    )
}
