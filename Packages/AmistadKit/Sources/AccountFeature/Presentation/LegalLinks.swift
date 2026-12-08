import AmistadCore
import Foundation

/// El aviso de privacidad y los términos, como se muestran en las dos apps: al entrar, en «Más» (Amistad) y en «Mi
/// cuenta» (Servidores).
///
/// Los de la app salen de llaves de compilación (`AMISTAD_PRIVACY_URL`, por omisión `<sitio>/privacidad`, y
/// `AMISTAD_TERMS_URL`, vacía = sin términos). Cuando el servidor manda los suyos (`config.texts`), mandan los del
/// servidor; lo que no mande (o no sea una dirección web) se queda con el de la app. Así siempre hay aviso de
/// privacidad, aunque el panel no lo haya llenado.
public struct LegalLinks: Equatable, Sendable {
    public let privacyURL: URL?
    public let termsURL: URL?

    public init(privacyURL: URL?, termsURL: URL?) {
        self.privacyURL = privacyURL
        self.termsURL = termsURL
    }

    /// Sin ninguno (para vistas previas y pruebas).
    public static let none = LegalLinks(privacyURL: nil, termsURL: nil)

    /// Hay algo que mostrar.
    public var isEmpty: Bool { privacyURL == nil && termsURL == nil }

    /// Los del servidor si los manda; lo que no, los de la app.
    public static func resolve(server: LegalTexts?, app: LegalLinks) -> LegalLinks {
        LegalLinks(
            privacyURL: server.flatMap { web($0.privacyUrl) } ?? app.privacyURL,
            termsURL: server.flatMap { web($0.termsUrl) } ?? app.termsURL
        )
    }

    /// Los de la app a partir de sus llaves de compilación: el aviso, o `<sitio>/privacidad` si la llave falta o no es
    /// una dirección web; los términos solo si su llave tiene una.
    public static func app(privacy: String?, terms: String?, site: URL) -> LegalLinks {
        LegalLinks(
            privacyURL: web(privacy) ?? site.appendingPathComponent("privacidad"),
            termsURL: web(terms)
        )
    }

    /// Una dirección web (`https` o `http`, con servidor); lo demás no se abre.
    private static func web(_ text: String?) -> URL? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host?.isEmpty == false else {
            return nil
        }
        return url
    }
}
