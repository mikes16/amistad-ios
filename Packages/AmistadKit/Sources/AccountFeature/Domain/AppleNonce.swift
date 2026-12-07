import Foundation

/// El nonce de «Iniciar sesión con Apple».
///
/// Apple recibe la huella (`hashed`, el sha256 en hexadecimal) y la devuelve dentro del token de identidad;
/// Supabase recibe el original (`raw`) y comprueba que su huella sea la del token. Así un token robado no
/// sirve para otra solicitud. Uno nuevo en cada intento.
public struct AppleNonce: Hashable, Sendable {
    public let raw: String
    public let hashed: String

    public init(raw: String, hashed: String) {
        self.raw = raw
        self.hashed = hashed
    }
}

/// Genera y revisa el nonce. Lo implementa `Data/` (la huella sale de `AmistadAPI`).
public protocol AppleNonceProviding: Sendable {
    /// Un nonce nuevo, aleatorio.
    func make() -> AppleNonce
    /// Si el token de identidad que entregó Apple trae la huella de este nonce.
    func matches(identityToken: String, nonce: AppleNonce) -> Bool
}
