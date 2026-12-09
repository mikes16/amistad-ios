import AuthenticationServices
import SwiftUI

/// Pedirle a la persona que confirme con «Iniciar sesión con Apple» justo antes de borrar su cuenta: una petición nueva
/// de `ASAuthorizationAppleIDProvider`, con la hoja del sistema (el `AuthorizationController` del entorno de SwiftUI,
/// que sabe desde dónde presentarla). Devuelve el código de autorización de esa confirmación, que la API usa una vez
/// para revocar el token; aquí no se guarda ni se escribe en ningún lado.
///
/// La decisión (cuándo se pide, qué pasa si se cancela o falla) es de `AccountViewModel`, que se prueba en Linux con
/// uno falso.
@MainActor
struct AppleIDConfirmation: AppleReauthorizing {
    let controller: AuthorizationController

    func confirm() async -> AppleReauthorization {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        // Sin nombre ni correo: solo la confirmación y su código.
        request.requestedScopes = []
        do {
            let result = try await controller.performRequest(request)
            guard case .appleID(let credential) = result,
                  let data = credential.authorizationCode,
                  let code = String(data: data, encoding: .utf8),
                  !code.isEmpty else {
                return .failed
            }
            // Quién confirmó: lo compara `AccountViewModel` con el Apple ID de la cuenta.
            return .authorized(AppleAuthorizationCode(code), user: credential.user)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return .cancelled
        } catch {
            return .failed
        }
    }
}
