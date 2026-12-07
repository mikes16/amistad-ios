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

/// La sesión, con una llave de la cuenta: lo que guarda el teléfono para una cuenta (los boletos sin señal)
/// lleva esta llave, y solo se entrega a la sesión que tiene la misma.
@MainActor
public protocol SessionAccount: SessionStatus {
    /// Una llave estable de la cuenta con sesión ahora: la misma cada vez que esa cuenta entra (también después
    /// de reiniciar la app), otra para otra cuenta. Es una huella: no se puede volver al identificador de la
    /// cuenta ni al token. `nil` sin sesión.
    var accountKey: String? { get }
}
