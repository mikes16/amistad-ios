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

    /// A dónde lleva un enlace: un aviso, un evento o un boleto compartido, en la app; un registro, en la app
    /// si hay sesión (sin sesión, el sitio); lo demás, el sitio.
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
        case nil:
            self = .web(url)
        }
    }
}
