import Foundation

/// Un pedazo de un texto escrito en el panel: texto, o una dirección que se puede tocar.
public enum TextPart: Hashable, Sendable {
    case text(String)
    /// Lo que se ve y a dónde lleva.
    case link(String, URL)
}

/// Un texto con sus direcciones (`https://…`, `http://…`, `www.…`) separadas para que se puedan tocar. La puntuación
/// que cierra una frase (`.`, `,`, `…`, y un `)` que no abrió la dirección) no es parte de ella. `www.` se abre con
/// `https://`. Una dirección empieza al principio del texto o después de un espacio o de lo que abre (`(`, `«`, `"`):
/// `hola@www.ejemplo.org` es un correo, no una dirección web.
public func textParts(_ text: String) -> [TextPart] {
    var parts: [TextPart] = []
    var plain = ""
    var index = text.startIndex
    while index < text.endIndex {
        let rest = text[index...]
        let lower = rest.prefix(8).lowercased()
        let startsLink = lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("www.")
        let atWordStart = index == text.startIndex || {
            let previous = text[text.index(before: index)]
            return previous.isWhitespace || "([{«\"'¿¡".contains(previous)
        }()
        if startsLink, atWordStart {
            var end = rest.firstIndex(where: { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" || $0 == "«" || $0 == "»" }) ?? text.endIndex
            // La puntuación del final es de la frase, no de la dirección; un `)` solo si la dirección no lo abrió
            // (`…/Saltillo_(Coahuila)`).
            while end > index, let last = text[..<end].last {
                if ".,;:!?]}'…".contains(last) {
                    end = text.index(before: end)
                } else if last == ")", text[index..<end].filter({ $0 == ")" }).count > text[index..<end].filter({ $0 == "(" }).count {
                    end = text.index(before: end)
                } else {
                    break
                }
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
