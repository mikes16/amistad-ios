import Foundation

/// Lo que abre una notificación o un enlace del sitio. La app lo convierte en su ruta (`AppLinks`); aquí vive
/// la decisión, para que se pruebe sin la app.
public enum LinkTarget: Hashable, Sendable {
    case announcement(id: String)
    case event(id: String)
    /// Mi registro: solo con sesión.
    case registration(id: String)
    /// Un boleto compartido: se ve sin sesión; guardarlo en mis boletos pide entrar.
    case sharedTicket(token: String)
    /// «Mi familia»: solo con sesión.
    case family
    /// Una invitación a una familia («¿Eres tú?»): se ve sin sesión; aceptarla pide entrar.
    case familyInvitation(token: String)
    /// Algo que la app no tiene, o que no puede abrir sin sesión: su página en el sitio, en el navegador.
    case web(URL)

    /// A dónde lleva una notificación que la persona tocó. `nil` si no trae nada que abrir.
    public init?(push: PushDestination, site: URL, isSignedIn: Bool) {
        switch push.kind {
        case .announcement:
            self = .announcement(id: push.refId)
        case .eventReminder, .registrationUpdate, .eventChange, .family, .staff, .unknown:
            guard let link = push.link else { return nil }
            self.init(url: link, site: site, isSignedIn: isSignedIn)
        }
    }

    /// A dónde lleva un enlace: un aviso, un evento, un boleto compartido o una invitación a una familia, en la app;
    /// un registro y mi familia, en la app si hay sesión (sin sesión, el sitio); lo demás, el sitio.
    public init(url: URL, site: URL, isSignedIn: Bool) {
        switch SiteLink(url, site: site) {
        case .announcement(let id):
            self = .announcement(id: id)
        case .event(let id):
            self = .event(id: id)
        case .registration(let id):
            self = isSignedIn ? .registration(id: id) : .web(url)
        case .sharedTicket(let token):
            self = .sharedTicket(token: token)
        case .family:
            self = isSignedIn ? .family : .web(url)
        case .familyInvitation(let token):
            self = .familyInvitation(token: token)
        // Lo de Servidores no se abre en Amistad.
        case .staffHome, .staffEvent, nil:
            self = .web(url)
        }
    }

    /// Dónde se abre en la app.
    public enum Placement: Hashable, Sendable {
        /// En la pila de la pestaña Inicio (se cambia a Inicio y se empuja), como si se hubiera llegado desde ahí:
        /// lo que puede pedir «Iniciar sesión» y seguir solo (registrarse, anotarse en la lista, guardar un pase)
        /// funciona igual que en el camino normal, porque la única hoja encima es la de «Iniciar sesión».
        case home
        /// En una hoja encima de la pestaña en la que esté la persona.
        case sheet
        /// En el navegador.
        case browser
    }

    /// Dónde se abre: un evento, un registro, un boleto compartido, mi familia y una invitación a una familia, en
    /// Inicio; un aviso, en una hoja; lo demás, en el navegador.
    public var placement: Placement {
        switch self {
        case .event, .registration, .sharedTicket, .family, .familyInvitation: .home
        case .announcement: .sheet
        case .web: .browser
        }
    }
}
