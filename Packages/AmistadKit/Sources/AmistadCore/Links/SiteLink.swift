import Foundation

/// Una página del sitio que tiene equivalente en la app. Las formas son las que manda la API
/// (`PublicLinksService`): `/a/<id>` es un aviso, `/eventos/<id>` un evento, `/registros/<id>` un registro,
/// `/boleto/<token>` un boleto compartido, `/familia` mi familia y `/familia/invitacion/<token>` una invitación a
/// una familia. `/e/<id>` es la forma corta de un evento que la app ya leía. `/servidores` y
/// `/servidores/eventos/<id>` son de la app Servidores (`PublicLinksService.staffEvent`).
///
/// Solo lee la dirección; a qué pantalla lleva lo decide `LinkTarget` (Amistad) o `StaffLinkTarget` (Servidores).
public enum SiteLink: Hashable, Sendable {
    case announcement(id: String)
    case event(id: String)
    case registration(id: String)
    /// Un boleto que alguien compartió (`shareTicket`): el token del enlace.
    case sharedTicket(token: String)
    /// Mi familia (las notificaciones de familia llevan aquí).
    case family
    /// Una invitación a unirme a una familia (`createFamilyInvitation`): el token del enlace.
    case familyInvitation(token: String)
    /// Servidores, sin evento.
    case staffHome
    /// Un evento en Servidores (mis permisos ahí).
    case staffEvent(id: String)

    /// `nil` si la dirección no es del sitio o no es una de esas páginas (`/servidores/…` es de Servidores).
    public init?(_ url: URL, site: URL) {
        guard let host = url.host?.lowercased(), let siteHost = site.host?.lowercased(),
              host == siteHost || host == "www." + siteHost || "www." + host == siteHost else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        switch parts.count {
        case 1 where parts[0] == "familia":
            self = .family
        case 1 where parts[0] == "servidores":
            self = .staffHome
        case 2 where !parts[1].isEmpty:
            switch parts[0] {
            case "a": self = .announcement(id: parts[1])
            case "eventos", "e": self = .event(id: parts[1])
            case "registros": self = .registration(id: parts[1])
            case "boleto": self = .sharedTicket(token: parts[1])
            default: return nil
            }
        case 3 where parts[0] == "familia" && parts[1] == "invitacion" && !parts[2].isEmpty:
            self = .familyInvitation(token: parts[2])
        case 3 where parts[0] == "servidores" && parts[1] == "eventos" && !parts[2].isEmpty:
            self = .staffEvent(id: parts[2])
        default:
            return nil
        }
    }
}

public extension SiteLink {
    /// La página de «Dar» del sitio (`/dar`, `PublicLinksService`): con `features.giving` apagada no se ofrece.
    static func isGiving(_ url: URL, site: URL) -> Bool {
        guard let host = url.host?.lowercased(), let siteHost = site.host?.lowercased(),
              host == siteHost || host == "www." + siteHost || "www." + host == siteHost else {
            return false
        }
        return url.path.split(separator: "/").first?.lowercased() == "dar"
    }
}
