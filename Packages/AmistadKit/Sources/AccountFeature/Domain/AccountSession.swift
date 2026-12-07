import AmistadCore
import Foundation

/// Entrar y salir de la cuenta. Lo implementa la app: guarda el token y registra o da de baja el teléfono.
@MainActor
public protocol AccountSession: SessionStatus {
    /// Entra con un token ya emitido.
    func signIn(token: String) async
    /// Sale de la cuenta.
    func signOut() async
}
