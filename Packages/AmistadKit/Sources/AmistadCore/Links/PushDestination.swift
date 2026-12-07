import Foundation

/// Una notificación que la persona tocó. La API manda en `data`: `type`, `id`, `title` y `link`.
public struct PushDestination: Hashable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case announcement
        case eventReminder = "event_reminder"
        case registrationUpdate = "registration_update"
        case eventChange = "event_change"
        case family
        case staff
        case unknown
    }

    public let kind: Kind
    /// Id de lo que anuncia: el aviso, el evento, el registro o la familia.
    public let refId: String
    /// La misma página en el sitio, por si la app todavía no tiene esa pantalla.
    public let link: URL?

    public var id: String { "\(kind.rawValue):\(refId)" }

    public init(kind: Kind, refId: String, link: URL?) {
        self.kind = kind
        self.refId = refId
        self.link = link
    }

    /// Lee el `data` de la notificación. `nil` si no trae `type` e `id`.
    public init?(userInfo: [AnyHashable: Any]) {
        guard let type = userInfo["type"] as? String, let refId = userInfo["id"] as? String else {
            return nil
        }
        self.init(kind: Kind(rawValue: type) ?? .unknown, refId: refId, link: webURL(userInfo["link"] as? String))
    }
}
