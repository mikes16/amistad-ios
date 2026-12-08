#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

// Toda la criptografía de la app vive en este archivo: CryptoKit en Apple y swift-crypto en Linux, con el mismo
// código. Ningún otro archivo los importa (`scripts/check_architecture.py` lo revisa).

/// SHA-256: la huella de las operaciones registradas, la del nonce de «Iniciar sesión con Apple», la llave de la
/// cuenta y la de los códigos de boleto (`codeHash` en la lista de Servidores).
public enum Hashing {
    /// El sha256 del texto en UTF-8, en hexadecimal con minúsculas.
    public static func sha256Hex(_ text: String) -> String {
        sha256(Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Los 32 bytes del sha256.
    public static func sha256(_ data: Data) -> Data {
        Data(SHA256.hash(data: data))
    }
}

/// Firmas Ed25519: las de los códigos de boleto, que Servidores revisa sin red con las llaves públicas de la API.
public enum Signatures {
    /// La firma (64 bytes) de `message` con la llave pública cruda (32 bytes). `false` si la llave no es una llave
    /// Ed25519 válida o la firma no coincide (también si no tiene 64 bytes).
    public static func isValidEd25519(signature: Data, message: Data, publicKey: Data) -> Bool {
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey) else {
            return false
        }
        return key.isValidSignature(signature, for: message)
    }
}
