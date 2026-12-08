import Foundation

/// Hexadecimal con minúsculas: la huella de un sha256 y la llave de una cuenta en un nombre de archivo. Un solo lugar
/// para ir y volver.
public enum Hex {
    /// Cada byte en dos dígitos hexadecimales, con minúsculas.
    public static func encode(_ data: Data) -> String {
        let digits = Array("0123456789abcdef")
        var text = ""
        text.reserveCapacity(data.count * 2)
        for byte in data {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 0x0F)])
        }
        return text
    }

    /// Los bytes de un texto hexadecimal (mayúsculas o minúsculas). `nil` si está vacío, tiene un número impar de
    /// dígitos o algo que no es hexadecimal.
    public static func decode(_ text: String) -> Data? {
        let characters = Array(text)
        guard !characters.isEmpty, characters.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(characters.count / 2)
        var index = 0
        while index < characters.count {
            guard let high = characters[index].hexDigitValue, let low = characters[index + 1].hexDigitValue else { return nil }
            bytes.append(UInt8(high << 4 | low))
            index += 2
        }
        return Data(bytes)
    }

    /// Un texto en UTF-8, en hexadecimal: un nombre de archivo seguro, sea cual sea el texto.
    public static func encode(text: String) -> String {
        encode(Data(text.utf8))
    }

    /// El texto en UTF-8 de un hexadecimal; `nil` si no es hexadecimal o no es UTF-8.
    public static func decodeText(_ text: String) -> String? {
        decode(text).flatMap { String(data: $0, encoding: .utf8) }
    }
}
