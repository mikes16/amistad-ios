import AmistadCore
import Foundation

/// El único lugar que convierte una notificación o un enlace del sitio en lo que la app abre. Qué se abre lo
/// decide `LinkTarget` (en `AmistadCore`, con sus pruebas); aquí solo se convierte en ruta.
enum AppLinks {
    /// Lo que se abre.
    enum Destination: Equatable {
        /// Una pantalla de la app. Se abre en una hoja, encima de la pestaña en la que esté la persona.
        case route(AppRoute)
        /// Algo que la app todavía no tiene: su página en el sitio, en el navegador.
        case web(URL)
    }

    /// A dónde lleva una notificación que la persona tocó. `nil` si no trae nada que abrir.
    ///
    /// - Parameter isSignedIn: un registro se abre en la app solo con sesión; sin ella, en el sitio.
    static func destination(for push: PushDestination, site: URL, isSignedIn: Bool) -> Destination? {
        LinkTarget(push: push, site: site, isSignedIn: isSignedIn).map(destination)
    }

    /// A dónde lleva un enlace: `/a/<id>` abre el aviso, `/eventos/<id>` el evento y `/registros/<id>` mi
    /// registro (con sesión); lo demás, el sitio.
    static func destination(for url: URL, site: URL, isSignedIn: Bool) -> Destination {
        destination(LinkTarget(url: url, site: site, isSignedIn: isSignedIn))
    }

    private static func destination(_ target: LinkTarget) -> Destination {
        switch target {
        case .announcement(let id):
            return .route(.announcementID(id))
        case .event(let id):
            return .route(.eventID(id))
        case .registration(let id):
            return .route(.registrationID(id))
        case .web(let url):
            return .web(url)
        }
    }
}
