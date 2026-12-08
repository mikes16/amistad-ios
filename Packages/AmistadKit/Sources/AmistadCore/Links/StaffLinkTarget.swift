import Foundation

/// Lo que abre en Servidores una notificación o un enlace del sitio. Como `LinkTarget` en Amistad: aquí vive la
/// decisión, con sus pruebas, y la app solo la convierte en ruta.
public enum StaffLinkTarget: Hashable, Sendable {
    /// «Hoy», sin evento.
    case home
    /// Un evento en Servidores: se abre en la pila de «Hoy» (no en una hoja), como si se hubiera llegado desde ahí.
    case event(id: String)
    /// Algo que Servidores no tiene: su página en el sitio, en el navegador.
    case web(URL)

    /// A dónde lleva un enlace: `/servidores` a «Hoy», `/servidores/eventos/<id>` al evento; lo demás, el sitio.
    public init(url: URL, site: URL) {
        switch SiteLink(url, site: site) {
        case .staffHome:
            self = .home
        case .staffEvent(let id):
            self = .event(id: id)
        default:
            self = .web(url)
        }
    }

    /// A dónde lleva una notificación de Servidores que la persona tocó (permisos que cambiaron, una solicitud
    /// aprobada). `nil` si no trae nada que abrir.
    public init?(push: PushDestination, site: URL) {
        guard let link = push.link else { return nil }
        self.init(url: link, site: site)
    }
}
