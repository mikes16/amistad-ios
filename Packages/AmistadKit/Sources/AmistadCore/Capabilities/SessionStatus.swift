import Foundation

/// Si la persona tiene sesión. Lo implementa `UserSession` (de Cuenta, armada por la app); las demás
/// funcionalidades solo preguntan.
///
/// Si la implementación es `@Observable`, leer `isSignedIn` desde una vista la vuelve a dibujar cuando cambia.
@MainActor
public protocol SessionStatus: AnyObject {
    var isSignedIn: Bool { get }
}
