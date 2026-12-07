import Foundation

/// Si la persona tiene sesión, y cuál. Lo implementa `UserSession` (de Cuenta, armada por la app); las
/// demás funcionalidades solo preguntan.
///
/// Si la implementación es `@Observable`, leer `isSignedIn` desde una vista la vuelve a dibujar cuando cambia.
@MainActor
public protocol SessionStatus: AnyObject {
    var isSignedIn: Bool { get }
    /// Cambia cada vez que se entra o se sale. Un view model la anota al pedir datos de la cuenta y, si al
    /// llegar la respuesta ya es otra, la descarta: es de otra sesión (otra cuenta, o ninguna).
    var generation: Int { get }
}
