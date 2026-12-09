import AmistadCore
import Foundation

/// Mi cuenta en la API. Todo pide sesión. La primera llamada a `me()` después de entrar crea la cuenta.
public protocol AccountRepository: Sendable {
    func me() async throws -> Me
    /// Guarda cambios a mi perfil (`updateMe`) y devuelve cómo quedó. Lo que no viene en `changes` no cambia.
    func updateMe(_ changes: ProfileChanges) async throws -> Me
    /// Borra mi cuenta (`deleteMe`), si se puede. Con una cuenta que tiene «Iniciar sesión con Apple», el código de la
    /// confirmación que Apple acaba de dar: la API lo usa una vez para revocar el token y no lo guarda. Se manda solo en
    /// esta llamada; nunca se guarda en el teléfono ni se escribe en bitácoras.
    func deleteMe(appleAuthorizationCode: AppleAuthorizationCode?) async throws -> AccountDeletion
    /// Lo que la app puede ver, antes de borrar, de lo que se lo impediría: mi persona, mi familia y mis registros
    /// próximos (`AccountDeletionCheck`). Ver `DeletionCheck`.
    func deletionCheck() async throws -> DeletionCheck
}
