import Foundation

/// Lo que se le pide al reproductor que pone la app en el hueco de `MessageScreen`: qué video y desde qué segundo.
/// Cuando cambia `key` («Empezar de nuevo», otro episodio), el reproductor se vuelve a armar.
public struct PlaybackRequest: Hashable, Sendable {
    public let videoId: String
    public let startSeconds: Double
    public let key: Int
}

/// Lo que avisa el reproductor de la app. Sin lógica del lado de la app: lo que significa lo decide el view model.
public enum PlaybackEvent: Equatable, Sendable {
    /// El segundo en que va.
    case time(Double)
    /// Lo que dura el video.
    case duration(Double)
    case playing
    case paused
    case ended
    /// No se puede reproducir aquí (no se permite embebido, no existe, falló la página).
    case failed
}

/// Una parte de un texto con enlaces tocables: texto, o un enlace con su dirección.
public enum TextPart: Hashable, Sendable {
    case text(String)
    case link(String, URL)

    /// Separa los enlaces `http(s)://…` de un texto.
    static func parts(of text: String) -> [TextPart] {
        var parts: [TextPart] = []
        var rest = Substring(text)
        while let range = rest.range(of: #"https?://[^\s<>"]+"#, options: .regularExpression) {
            if range.lowerBound > rest.startIndex {
                parts.append(.text(String(rest[rest.startIndex ..< range.lowerBound])))
            }
            var link = String(rest[range])
            // Lo que cierra la frase no es parte del enlace.
            while let last = link.last, ".,;:)!?".contains(last) {
                link.removeLast()
            }
            let end = rest.index(range.lowerBound, offsetBy: link.count)
            if let url = URL(string: link) {
                parts.append(.link(link, url))
            } else {
                parts.append(.text(link))
            }
            rest = rest[end...]
        }
        if !rest.isEmpty {
            parts.append(.text(String(rest)))
        }
        return parts
    }
}
