import Foundation

/// Lo que se le pide al reproductor que pone la app en el hueco de `MessageScreen`: qué video, desde qué segundo y
/// si debe quedarse en pausa. Cuando cambia `key` («Empezar de nuevo», «Reintentar»), el reproductor se vuelve a
/// armar. Cuando `paused` se vuelve `true` (la pantalla dejó de verse, la app pasó a segundo plano), se pausa.
public struct PlaybackRequest: Hashable, Sendable {
    public let videoId: String
    public let startSeconds: Double
    public let key: Int
    public let paused: Bool

    public init(videoId: String, startSeconds: Double, key: Int, paused: Bool = false) {
        self.videoId = videoId
        self.startSeconds = startSeconds
        self.key = key
        self.paused = paused
    }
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
            // Lo que cierra la frase no es parte del enlace; un paréntesis, solo si sobra.
            while let last = link.last, ".,;:!?)".contains(last) {
                if last == ")", link.filter({ $0 == "(" }).count >= link.filter({ $0 == ")" }).count { break }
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
