import Foundation

/// Frases juntas en un solo texto, cada una con su puntuación: la que no termina en `.`, `!`, `?` o `…` (un mensaje
/// del panel, p. ej.) lleva su punto. Así «Actualiza Servidores» y «No se cobró nada.» quedan «Actualiza Servidores. No
/// se cobró nada.». Las vacías no cuentan.
public enum Sentences {
    public static func join(_ parts: [String?]) -> String {
        parts.compactMap { part -> String? in
            guard let text = part?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text.last.map { ".!?…".contains($0) } == true ? text : text + "."
        }
        .joined(separator: " ")
    }

    public static func join(_ parts: String?...) -> String {
        join(parts)
    }
}
