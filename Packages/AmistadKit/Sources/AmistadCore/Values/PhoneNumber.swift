import Foundation

/// Un celular escrito por la persona, con la regla única de la API para todo celular (`isValidPhone`, en
/// `common/util/phone.ts`: el perfil, los invitados, la taquilla, el panel, los grupos y los formularios):
///
/// - Lo que rodea al texto se recorta (`trimmed(_:)`, como `trim()` de JavaScript), y se manda recortado.
/// - Después: un `+` opcional, solo al principio; dígitos 0–9 y, como separadores, solo espacio, guion, punto y
///   paréntesis. Nada de tabuladores, saltos de línea ni otros espacios por dentro, ni un `+` en otro lugar.
/// - Hasta 25 caracteres, y de 10 a 15 dígitos (uno de México, con o sin la lada del país).
///
/// Un celular ya guardado que no la cumple se queda como está: la API solo lo pide otra vez al editarlo, y al pedir
/// unirse a un grupo no lo usa (usa el que se escriba). Es el único validador de celulares de las dos apps: el perfil
/// («Mi cuenta» y «Completar perfil»), «Quiero unirme» de un grupo y la taquilla de Servidores.
public enum PhoneNumber {
    /// Los caracteres que puede tener, ya recortado.
    public static let maxLength = 25
    /// Cuántos dígitos.
    public static let digits = 10...15
    /// Lo que dice la API cuando un celular no la cumple (`INVALID_PHONE_MESSAGE`).
    public static let problem = "Escribe un celular válido (de 10 a 15 dígitos)."

    /// Lo que JavaScript cuenta como espacio al recortar: `WhiteSpace` y `LineTerminator` de ECMAScript.
    private static let spaces: Set<Unicode.Scalar> = {
        var set: Set<Unicode.Scalar> = ["\u{9}", "\u{A}", "\u{B}", "\u{C}", "\u{D}", " ", "\u{A0}", "\u{1680}",
                                        "\u{2028}", "\u{2029}", "\u{202F}", "\u{205F}", "\u{3000}", "\u{FEFF}"]
        for value in 0x2000...0x200A {
            set.insert(Unicode.Scalar(value)!)
        }
        return set
    }()

    /// Los separadores que acepta entre los dígitos.
    private static let separators: Set<Unicode.Scalar> = [" ", "-", ".", "(", ")"]

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar)
    }

    /// El texto sin espacios al principio ni al final, como lo recorta la API: lo que se manda.
    public static func trimmed(_ value: String) -> String {
        var scalars = Substring(value).unicodeScalars[...]
        while let first = scalars.first, spaces.contains(first) { scalars.removeFirst() }
        while let last = scalars.last, spaces.contains(last) { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Cumple la regla, ya recortado: la forma, el largo y los dígitos.
    public static func isValid(_ value: String) -> Bool {
        let text = trimmed(value)
        guard text.utf16.count <= maxLength else { return false }
        var scalars = Substring(text).unicodeScalars[...]
        if scalars.first == "+" { scalars.removeFirst() }
        guard !scalars.isEmpty, scalars.allSatisfy({ isDigit($0) || separators.contains($0) }) else { return false }
        return digits.contains(scalars.filter(isDigit).count)
    }
}
