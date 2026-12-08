import Foundation

/// Un pedazo de un texto escrito en el panel: texto, o una dirección que se puede tocar.
public enum TextPart: Hashable, Sendable {
    case text(String)
    /// Lo que se ve y a dónde lleva.
    case link(String, URL)
}

/// Un texto con sus direcciones (`https://…`, `http://…`, `www.…`) separadas para que se puedan tocar. La puntuación
/// que cierra una frase (`.`, `,`, `)`…) no es parte de la dirección. `www.` se abre con `https://`.
public func textParts(_ text: String) -> [TextPart] {
    var parts: [TextPart] = []
    var plain = ""
    var index = text.startIndex
    while index < text.endIndex {
        let rest = text[index...]
        let lower = rest.prefix(8).lowercased()
        let startsLink = lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("www.")
        let atWordStart = index == text.startIndex || !(text[text.index(before: index)].isLetter || text[text.index(before: index)].isNumber)
        if startsLink, atWordStart {
            var end = rest.firstIndex(where: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" || $0 == "«" || $0 == "»" }) ?? text.endIndex
            // La puntuación del final es de la frase, no de la dirección.
            while end > index, let last = text[..<end].last, ".,;:!?)]}'".contains(last) {
                end = text.index(before: end)
            }
            let candidate = String(text[index..<end])
            let address = candidate.lowercased().hasPrefix("www.") ? "https://\(candidate)" : candidate
            if let url = URL(string: address), url.host?.contains(".") == true {
                if !plain.isEmpty {
                    parts.append(.text(plain))
                    plain = ""
                }
                parts.append(.link(candidate, url))
                index = end
                continue
            }
        }
        plain.append(text[index])
        index = text.index(after: index)
    }
    if !plain.isEmpty { parts.append(.text(plain)) }
    return parts
}
