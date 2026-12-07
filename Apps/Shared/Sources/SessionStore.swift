import AmistadAPI
import AmistadCore
import Foundation
import Observation

/// El token vigente, legible desde cualquier hilo: de aquí lo toma el cliente de la API.
final class TokenBox: AccessTokenProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func set(_ token: String?) {
        lock.lock()
        value = token
        lock.unlock()
    }

    private func current() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func accessToken() async -> String? {
        current()
    }
}

/// La sesión de la persona: el token guardado en el llavero.
///
/// Hoy guarda un token ya emitido. El inicio de sesión real es con Supabase Auth (el mismo proyecto que
/// valida la API): cuando estén su dirección y su llave pública, aquí entra su SDK, que también renueva
/// el token. Mientras tanto, en desarrollo se entra con un token `dev:<uuid>` contra una API local.
///
/// Las funcionalidades no la ven: preguntan por `SessionStatus`, y entran o salen por `AccountSession`
/// (`AppSession`, que además registra o da de baja el teléfono).
@MainActor
@Observable
final class SessionStore: SessionStatus {
    private(set) var isSignedIn: Bool

    @ObservationIgnored let tokens = TokenBox()

    private static let account = "access-token"

    init() {
        let stored = Keychain.read(Self.account) ?? ProcessInfo.processInfo.environment["AMISTAD_DEV_TOKEN"]
        isSignedIn = stored != nil
        tokens.set(stored)
    }

    func signIn(token: String) {
        Keychain.write(token, account: Self.account)
        tokens.set(token)
        isSignedIn = true
    }

    func signOut() {
        Keychain.delete(Self.account)
        tokens.set(nil)
        isSignedIn = false
    }
}
