import Foundation

/// Una página del sitio que tiene equivalente en la app. Las formas son las que manda la API
/// (`PublicLinksService`): `/a/<id>` es un aviso, `/eventos/<id>` un evento, `/registros/<id>` un registro y
/// `/boleto/<token>` un boleto compartido. `/e/<id>` es la forma corta de un evento que la app ya leía.
///
/// Solo lee la dirección; a qué pantalla lleva lo decide `LinkTarget`.
public enum SiteLink: Hashable, Sendable {
    case announcement(id: String)
    case event(id: String)
    case registration(id: String)
    /// Un boleto que alguien compartió (`shareTicket`): el token del enlace.
    case sharedTicket(token: String)

    /// `nil` si la dirección no es del sitio o no es una de esas páginas (`/servidores/…` es de Servidores).
    public init?(_ url: URL, site: URL) {
        guard let host = url.host?.lowercased(), let siteHost = site.host?.lowercased(),
              host == siteHost || host == "www." + siteHost || "www." + host == siteHost else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        switch parts[0] {
        case "a": self = .announcement(id: parts[1])
        case "eventos", "e": self = .event(id: parts[1])
        case "registros": self = .registration(id: parts[1])
        case "boleto": self = .sharedTicket(token: parts[1])
        default: return nil
        }
    }
}
