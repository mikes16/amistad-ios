import AmistadCore
import Foundation

/// El único lugar que convierte una notificación o un enlace del sitio en lo que la app abre.
enum AppLinks {
    /// Lo que se abre.
    enum Destination: Equatable {
        /// Una pantalla de la app. Se abre en una hoja, encima de la pestaña en la que esté la persona.
        case route(AppRoute)
        /// Algo que la app todavía no tiene: su página en el sitio, en el navegador.
        case web(URL)
    }

    /// A dónde lleva una notificación que la persona tocó. `nil` si no trae nada que abrir.
    static func destination(for push: PushDestination, site: URL) -> Destination? {
        switch push.kind {
        case .announcement:
            return .route(.announcementID(push.refId))
        case .eventReminder, .registrationUpdate, .eventChange, .family, .staff, .unknown:
            return push.link.map { destination(for: $0, site: site) }
        }
    }

    /// A dónde lleva un enlace. `/a/<id>` abre el aviso en la app; lo demás, el sitio.
    ///
    /// `/e/<id>` todavía abre el sitio: la pantalla de evento necesita el evento completo y la app no tiene
    /// registrada la operación que lo pide por id (`event`). Llega con el paso 3 del plan, con su
    /// entrada en `trusted-documents/`.
    static func destination(for url: URL, site: URL) -> Destination {
        switch SiteLink(url, site: site) {
        case .announcement(let id):
            return .route(.announcementID(id))
        case .event, nil:
            return .web(url)
        }
    }
}
