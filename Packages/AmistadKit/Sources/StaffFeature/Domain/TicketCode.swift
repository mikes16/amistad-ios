import AmistadCore
import Foundation

// El código de un boleto, como lo dibuja el QR de Amistad y lo firma la API (`modules/tickets/ticket-codes.ts`):
//
//     AMS1.<keyId>.<random>.<signature>
//
// - `AMS1`: formato y versión.
// - `<keyId>`: de 1 a 8 de `[a-z0-9]`, qué llave lo firmó (las llaves rotan).
// - `<random>`: 16 bytes al azar en base64url (22 caracteres).
// - `<signature>`: la firma Ed25519 del texto ASCII `AMS1.<keyId>.<random>`, en base64url (86 caracteres).
//
// La lista guardada no trae el código: trae su huella (`codeHash`, el SHA-256 del texto del código en base64url).
// Revisar un código sin red es: su forma, su firma con la llave de su `keyId` y buscar su huella en la lista.

/// Un código con la forma de los de Amistad (todavía sin revisar su firma).
public struct TicketCode: Hashable, Sendable {
    /// El texto tal cual se manda a la API (sin espacios alrededor).
    public let text: String
    public let keyId: String
    public let random: String
    public let signature: String

    /// Lo que firmó la API: `AMS1.<keyId>.<random>`.
    public var signedText: String { "AMS1.\(keyId).\(random)" }

    /// Lee un código. `nil` si no tiene exactamente la forma de los de Amistad (la misma expresión que la API).
    public init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "AMS1",
              (1...8).contains(parts[1].count), parts[1].unicodeScalars.allSatisfy(Self.isKeyIdCharacter),
              parts[2].count == 22, parts[2].unicodeScalars.allSatisfy(Base64URL.isAlphabet),
              parts[3].count == 86, parts[3].unicodeScalars.allSatisfy(Base64URL.isAlphabet) else {
            return nil
        }
        self.text = text
        keyId = parts[1]
        random = parts[2]
        signature = parts[3]
    }

    private static func isKeyIdCharacter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
    }
}

/// base64url sin relleno (RFC 4648 §5), como lo escribe la API (`Buffer.toString('base64url')`).
public enum Base64URL {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".unicodeScalars)

    static func isAlphabet(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-" || scalar == "_"
    }

    public static func encode(_ data: Data) -> String {
        var text = ""
        text.reserveCapacity((data.count * 4 + 2) / 3)
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 6 {
                bits -= 6
                text.unicodeScalars.append(alphabet[Int((buffer >> UInt32(bits)) & 0x3F)])
            }
        }
        if bits > 0 {
            text.unicodeScalars.append(alphabet[Int((buffer << UInt32(6 - bits)) & 0x3F)])
        }
        return text
    }

    /// Los bytes de un texto en base64url sin relleno. `nil` si trae otro carácter, si su largo no corresponde a
    /// bytes enteros o si sobran bits distintos de cero al final: solo se acepta la forma que escribe la API, así un
    /// código con el último carácter cambiado no pasa por el mismo.
    public static func decode(_ text: String) -> Data? {
        guard text.count % 4 != 1 else { return nil }
        var data = Data()
        data.reserveCapacity(text.count * 3 / 4)
        var buffer: UInt32 = 0
        var bits = 0
        for scalar in text.unicodeScalars {
            guard let value = sextet(scalar) else { return nil }
            buffer = (buffer << 6) | value
            bits += 6
            if bits >= 8 {
                bits -= 8
                data.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        // Lo que sobra (2 o 4 bits) debe ser cero en la forma canónica.
        guard buffer & ((1 << UInt32(bits)) - 1) == 0 else { return nil }
        return data
    }

    private static func sextet(_ scalar: Unicode.Scalar) -> UInt32? {
        switch scalar {
        case "A"..."Z": return scalar.value - 65
        case "a"..."z": return scalar.value - 97 + 26
        case "0"..."9": return scalar.value - 48 + 52
        case "-": return 62
        case "_": return 63
        default: return nil
        }
    }
}

/// La criptografía que necesita revisar un boleto sin red. La implementa la capa de datos con CryptoKit (Apple) o
/// swift-crypto (Linux), en un solo archivo de `AmistadAPI`; el dominio solo la pide.
public protocol TicketCrypto: Sendable {
    /// Los 32 bytes del SHA-256.
    func sha256(_ data: Data) -> Data
    /// La firma Ed25519 (64 bytes) de `message` con la llave pública cruda (32 bytes).
    func isValidSignature(_ signature: Data, of message: Data, publicKey: Data) -> Bool
}

/// Qué se sabe de un código sin red, antes de buscarlo en la lista.
public enum CodeCheck: Hashable, Sendable {
    /// No tiene la forma de un código de Amistad (otro QR, una dirección, un texto cortado).
    case malformed
    /// Tiene la forma, pero ninguna de las llaves guardadas es la suya (`keyId`): no se puede comprobar, que no es
    /// lo mismo que falso. Pasa con una llave nueva que todavía no llega a este teléfono.
    case unknownKey(String)
    /// La firma no coincide con su llave: no lo hizo la API.
    case forged
    /// La firma es de la API. `codeHash` es la huella con que se busca en la lista.
    case signed(TicketCode, codeHash: String)
}

/// Revisa la forma y la firma de un código con las llaves de mis permisos guardados (`StaffProfile.ticketKeys`), y
/// calcula su huella. No sabe de listas ni de eventos.
public struct TicketVerifier: Sendable {
    private let keys: [String: Data]
    private let crypto: any TicketCrypto

    /// Solo cuentan las llaves Ed25519 de 32 bytes; las demás son como si no estuvieran.
    public init(keys: [TicketKey], crypto: any TicketCrypto) {
        var usable: [String: Data] = [:]
        for key in keys where key.algorithm == "Ed25519" {
            if let raw = Base64URL.decode(key.publicKey), raw.count == 32 {
                usable[key.keyId] = raw
            }
        }
        self.keys = usable
        self.crypto = crypto
    }

    public func check(_ raw: String) -> CodeCheck {
        guard let code = TicketCode(raw) else { return .malformed }
        guard let key = keys[code.keyId] else { return .unknownKey(code.keyId) }
        guard let signature = Base64URL.decode(code.signature),
              crypto.isValidSignature(signature, of: Data(code.signedText.utf8), publicKey: key) else {
            return .forged
        }
        return .signed(code, codeHash: codeHash(of: code.text))
    }

    /// La huella con que la lista trae cada boleto: el SHA-256 del texto del código (UTF-8), en base64url.
    public func codeHash(of text: String) -> String {
        Base64URL.encode(crypto.sha256(Data(text.utf8)))
    }
}
