import AmistadAPI
import Foundation

/// El nonce de «Iniciar sesión con Apple»: 32 caracteres aleatorios y su sha256.
struct AppleNonceGenerator: AppleNonceProviding {
    /// Letras, números y `-._`: lo que Apple y Supabase aceptan sin escaparlo.
    static let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
    static let length = 32

    func make() -> AppleNonce {
        var generator = SystemRandomNumberGenerator()
        let raw = String((0..<Self.length).map { _ in Self.characters.randomElement(using: &generator)! })
        return Self.nonce(raw: raw)
    }

    /// El nonce de un texto dado: lo que Apple recibe es su sha256 en hexadecimal.
    static func nonce(raw: String) -> AppleNonce {
        AppleNonce(raw: raw, hashed: Hashing.sha256Hex(raw))
    }

    func matches(identityToken: String, nonce: AppleNonce) -> Bool {
        guard let claim = Self.nonceClaim(of: identityToken) else { return false }
        return claim == nonce.hashed
    }

    /// El `nonce` del token de identidad (un JWT): la segunda parte, en base64url, es JSON.
    ///
    /// No revisa la firma: eso lo hace Supabase con las llaves de Apple. Aquí solo se confirma que el token
    /// es la respuesta a esta solicitud antes de mandarlo.
    static func nonceClaim(of jwt: String) -> String? {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var base64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64),
              let claims = try? JSONDecoder().decode(Claims.self, from: data) else {
            return nil
        }
        return claims.nonce
    }

    private struct Claims: Decodable {
        let nonce: String?
    }
}
