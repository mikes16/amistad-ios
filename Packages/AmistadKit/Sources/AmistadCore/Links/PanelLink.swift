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
        guard !text.isEmpty, !text.contains(where: \.isWhitespace), !text.hasPrefix("//") else { return nil }
        // Con esquema de verdad (`https:`, `mailto:`). Lo de antes de `:` con un punto no es un esquema: es un servidor
        // con puerto (`ejemplo.org:8080`).
        if let scheme = scheme(of: text) {
            guard let url = URL(string: text) else { return nil }
            switch scheme {
            case "https", "http":
                return url.host?.isEmpty == false ? url : nil
            case "mailto", "tel":
                return url
            default:
                return nil
            }
        }
        let firstSegment = text.split(separator: "/", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        if !text.hasPrefix("/"), firstSegment.contains(".") || firstSegment.contains(":") {
            // Sin esquema y con punto: una dirección solo si su servidor se ve como uno (`www.…` o un dominio de la
            // web, con puerto o sin él). Si no (`guia.pdf`), ante la duda no hay a dónde ir.
            guard looksLikeHost(firstSegment) else { return nil }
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

    /// El esquema de un texto (`https`, `mailto`…), en minúsculas, o `nil` si no empieza con uno.
    private static func scheme(of text: String) -> String? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let candidate = text[..<colon]
        guard let first = candidate.first, first.isLetter,
              candidate.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" }) else { return nil }
        return candidate.lowercased()
    }

    /// Los dominios de la web que se aceptan sin esquema (además de `www.…`).
    private static let webDomains: Set<String> = [
        "org", "com", "net", "mx", "edu", "gob", "info", "io", "app", "church", "us", "es", "co", "tv", "me", "dev", "live",
    ]

    /// `somosamistad.org`, `www.ejemplo.com`, `ejemplo.org:8080`: letras, números y guiones separados por puntos, que
    /// empiezan con `www` o terminan en un dominio de la web, con un puerto opcional.
    private static func looksLikeHost(_ text: String) -> Bool {
        var host = Substring(text)
        if let colon = text.firstIndex(of: ":") {
            let port = text[text.index(after: colon)...]
            guard !port.isEmpty, port.allSatisfy(\.isNumber) else { return false }
            host = text[..<colon]
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }) else { return false }
        return labels.first?.lowercased() == "www" || webDomains.contains(labels.last!.lowercased())
    }
}
