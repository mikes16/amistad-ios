import AmistadCore
import Foundation
import Observation

/// Entrada a la cuenta.
///
/// El inicio de sesión real es con Supabase Auth y todavía no está conectado: faltan la dirección del
/// proyecto y su llave pública. Mientras tanto, en compilaciones de desarrollo se puede entrar con un token
/// `dev:<uuid>` contra una API local que tenga `AUTH_DEV_TOKENS=true`.
@MainActor
@Observable
public final class SignInViewModel {
    /// Lo que se escribe en el campo del token de desarrollo.
    public var token = ""
    /// Si se ofrece entrar con un token de desarrollo. La app lo enciende solo en compilaciones de desarrollo.
    public let allowsDevToken: Bool

    private let session: any AccountSession

    public init(session: any AccountSession, allowsDevToken: Bool) {
        self.session = session
        self.allowsDevToken = allowsDevToken
    }

    /// «Entrar» se habilita con algo escrito.
    public var canSubmit: Bool { !trimmedToken.isEmpty }

    public func submit() async {
        await session.signIn(token: trimmedToken)
    }

    private var trimmedToken: String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
