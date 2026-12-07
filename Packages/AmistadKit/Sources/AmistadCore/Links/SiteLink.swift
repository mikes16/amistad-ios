import Foundation

/// Una página del sitio que tiene equivalente en la app: `/a/<id>` es un aviso y `/e/<id>` un evento.
///
/// Solo lee la dirección; a qué pantalla lleva lo decide la app (`AppLinks`).
public enum SiteLink: Hashable, Sendable {
    case announcement(id: String)
    case event(id: String)

    /// `nil` si la dirección no es del sitio o no es una de esas páginas.
    public init?(_ url: URL, site: URL) {
        guard let host = url.host?.lowercased(), let siteHost = site.host?.lowercased(),
              host == siteHost || host == "www." + siteHost || "www." + host == siteHost else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        switch parts[0] {
        case "a": self = .announcement(id: parts[1])
        case "e": self = .event(id: parts[1])
        default: return nil
        }
    }
}
