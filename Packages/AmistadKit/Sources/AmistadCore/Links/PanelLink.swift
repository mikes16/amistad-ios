import Foundation

public extension LinkTarget {
    /// A dónde lleva un enlace que se escribió en el panel (un atajo de Inicio): una dirección completa, una ruta del
    /// sitio (`/eventos/<id>`, `eventos/<id>`) o una dirección sin esquema (`somosamistad.org/dar`, que se abre con
    /// `https://`). Lo que la app tiene se abre en la app (`init(url:site:isSignedIn:)`); lo demás, en el navegador.
    ///
    /// `nil` si no hay a dónde ir: vacío, con espacios, o un esquema que no es de la web, el correo o el teléfono
    /// (`javascript:`…). Así un atajo nunca es un mosaico que no hace nada: si no hay a dónde ir, no se pinta.
    init?(link: String, site: URL, isSignedIn: Bool) {
        guard let url = Self.url(fromLink: link, site: site) else { return nil }
        self.init(url: url, site: site, isSignedIn: isSignedIn)
    }

    /// La dirección de un enlace del panel, o `nil` si no hay a dónde ir (ver `init(link:site:isSignedIn:)`).
    static func url(fromLink link: String, site: URL) -> URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(), Self.isScheme(text, scheme) {
            switch scheme {
            case "https", "http":
                return url.host?.isEmpty == false ? url : nil
            case "mailto", "tel":
                return url
            default:
                return nil
            }
        }
        if text.hasPrefix("//") { return nil }
        let firstSegment = text.split(separator: "/", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        if !text.hasPrefix("/"), Self.looksLikeHost(firstSegment) {
            return URL(string: "https://\(text)")
        }
        // Una ruta del sitio, con o sin la diagonal del principio.
        let path = text.hasPrefix("/") ? text : "/\(text)"
        guard var components = URLComponents(url: site, resolvingAgainstBaseURL: false),
              let relative = URLComponents(string: path) else { return nil }
        components.path = relative.path
        components.query = relative.query
        components.fragment = relative.fragment
        return components.url
    }

    /// `URL(string:)` también lee como esquema lo de antes de `:` en `ejemplo.org:8080`: solo cuenta si el texto
    /// empieza así de verdad (`https:`, `mailto:`), no si es un servidor con puerto.
    private static func isScheme(_ text: String, _ scheme: String) -> Bool {
        !scheme.contains(".")
    }

    /// `somosamistad.org`, `www.ejemplo.com`: letras, números y guiones separados por puntos, con al menos un punto.
    private static func looksLikeHost(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }
}
