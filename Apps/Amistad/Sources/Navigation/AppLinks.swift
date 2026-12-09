import AmistadCore
import Foundation

/// El único lugar que convierte una notificación o un enlace del sitio en lo que la app abre. Qué se abre y
/// dónde lo decide `LinkTarget` (en `AmistadCore`, con sus pruebas: `placement`); aquí solo se convierte en ruta.
enum AppLinks {
    /// Lo que se abre.
    enum Destination: Equatable {
        /// Una pantalla de la app, en la pila de Inicio (`LinkTarget.Placement.home`).
        case home(AppRoute)
        /// Una pantalla de la app, en una hoja encima de la pestaña en la que esté la persona.
        case sheet(AppRoute)
        /// Algo que la app todavía no tiene: su página en el sitio, en el navegador.
        case web(URL)
    }

    /// A dónde lleva una notificación que la persona tocó. `nil` si no trae nada que abrir.
    ///
    /// - Parameter isSignedIn: un registro se abre en la app solo con sesión; sin ella, en el sitio.
    static func destination(for push: PushDestination, site: URL, isSignedIn: Bool) -> Destination? {
        LinkTarget(push: push, site: site, isSignedIn: isSignedIn).map(destination)
    }

    /// A dónde lleva un enlace: `/a/<id>` abre el aviso, `/eventos/<id>` el evento, `/registros/<id>` mi
    /// registro (con sesión), `/boleto/<token>` un boleto compartido, `/familia` mi familia (con sesión) y
    /// `/familia/invitacion/<token>` «¿Eres tú?»; lo demás, el sitio.
    static func destination(for url: URL, site: URL, isSignedIn: Bool) -> Destination {
        destination(LinkTarget(url: url, site: site, isSignedIn: isSignedIn))
    }

    /// Un enlace del sitio que llegó a la app (enlace universal): lo que abre en la app. `nil` si no es del sitio
    /// o no tiene pantalla en la app; esos los atiende quien sí los conoce (p. ej. el regreso del banco de Stripe).
    static func appDestination(for url: URL, site: URL, isSignedIn: Bool) -> AppRoute? {
        guard url.scheme == "https", SiteLink(url, site: site) != nil else { return nil }
        switch destination(for: url, site: site, isSignedIn: isSignedIn) {
        case .home(let route), .sheet(let route): return route
        case .web: return nil
        }
    }

    /// Un enlace del sitio que llegó a la app, ya con dónde se abre. `nil` como `appDestination`.
    static func appLink(for url: URL, site: URL, isSignedIn: Bool) -> Destination? {
        guard appDestination(for: url, site: site, isSignedIn: isSignedIn) != nil else { return nil }
        return destination(for: url, site: site, isSignedIn: isSignedIn)
    }

    /// La ruta de algo que la app tiene; `nil` si es del navegador.
    static func route(for target: LinkTarget) -> AppRoute? {
        switch destination(target) {
        case .home(let route), .sheet(let route): return route
        case .web: return nil
        }
    }

    /// Lo que se abre y dónde, para algo que ya se decidió (`LinkTarget`).
    static func destination(_ target: LinkTarget) -> Destination {
        let route: AppRoute
        switch target {
        case .announcement(let id):
            route = .announcementID(id)
        case .event(let id):
            route = .eventID(id)
        case .registration(let id):
            route = .registrationID(id)
        case .sharedTicket(let token):
            route = .sharedTicket(token: token)
        case .family:
            route = .family
        case .familyInvitation(let token):
            route = .familyInvitation(token: token)
        case .web(let url):
            return .web(url)
        }
        switch target.placement {
        case .home: return .home(route)
        case .sheet, .browser: return .sheet(route)
        }
    }
}
