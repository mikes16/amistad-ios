import AmistadCore
import Foundation

/// Mi cuenta en la API. Todo pide sesión. La primera llamada a `me()` después de entrar crea la cuenta.
public protocol AccountRepository: Sendable {
    func me() async throws -> Me
    /// Guarda cambios a mi perfil (`updateMe`) y devuelve cómo quedó. Lo que no viene en `changes` no cambia.
    func updateMe(_ changes: ProfileChanges) async throws -> Me
    /// Borra mi cuenta (`deleteMe`), si se puede.
    func deleteMe() async throws -> AccountDeletion
}
