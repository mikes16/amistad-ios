import Foundation

/// Un celular con el que quien dirige un grupo puede contactar a la persona, con las mismas reglas que la API al
/// pedir unirse (`requestToJoinGroup`, en `groups.service.ts` y `groups.inputs.ts`):
///
/// - Escrito (`PHONE_PATTERN`): solo `+`, dígitos 0–9, espacios, paréntesis, puntos y guiones, de 7 a 25 caracteres.
/// - El número (`isValidPhone`): de 10 a 15 dígitos 0–9 (uno de México, con o sin la lada del país). Es lo que la
///   API revisa también del celular del perfil, que con sesión manda sobre el escrito.
///
/// Los espacios son los de JavaScript (`\s` y `trim()`), que es con lo que la API revisa y recorta. Lo usan
/// «Quiero unirme» y el perfil («Mi cuenta» y «Completar perfil»), para que un celular guardado sirva para unirse.
public enum ContactPhone {
    /// Lo que JavaScript cuenta como espacio: `WhiteSpace` y `LineTerminator` de ECMAScript.
    private static let spaces: Set<Unicode.Scalar> = {
        var set: Set<Unicode.Scalar> = ["\u{9}", "\u{A}", "\u{B}", "\u{C}", "\u{D}", " ", "\u{A0}", "\u{1680}",
                                        "\u{2028}", "\u{2029}", "\u{202F}", "\u{205F}", "\u{3000}", "\u{FEFF}"]
        for value in 0x2000...0x200A {
            set.insert(Unicode.Scalar(value)!)
        }
        return set
    }()

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0"..."9").contains(scalar)
    }

    /// El texto sin espacios al principio ni al final, como lo recorta la API.
    public static func trimmed(_ value: String) -> String {
        var scalars = Substring(value).unicodeScalars[...]
        while let first = scalars.first, spaces.contains(first) { scalars.removeFirst() }
        while let last = scalars.last, spaces.contains(last) { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Tiene de 10 a 15 dígitos 0–9, en cualquier formato: lo que la API revisa del número.
    public static func hasValidDigits(_ value: String) -> Bool {
        (10...15).contains(value.unicodeScalars.filter(isDigit).count)
    }

    /// Se puede mandar tal como está escrito: los caracteres y el largo que acepta la API, y de 10 a 15 dígitos.
    public static func isValid(_ value: String) -> Bool {
        let allowed: Set<Unicode.Scalar> = ["+", "(", ")", ".", "-"]
        let scalars = value.unicodeScalars
        guard (7...25).contains(value.utf16.count),
              scalars.allSatisfy({ isDigit($0) || allowed.contains($0) || spaces.contains($0) }) else { return false }
        return hasValidDigits(value)
    }
}
