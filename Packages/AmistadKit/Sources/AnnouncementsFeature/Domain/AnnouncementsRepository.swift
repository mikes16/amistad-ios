import AmistadCore
import Foundation

/// El buzón de avisos.
public protocol AnnouncementsRepository: Sendable {
    /// Una página del buzón. Sin sesión trae los avisos para todos, sin leídos.
    func inbox(after cursor: String?) async throws -> AnnouncementInbox

    /// Un aviso por id: es a donde lleva una notificación de tipo `announcement`.
    func announcement(id: Announcement.ID) async throws -> Announcement

    /// Marca el buzón como leído hasta `id`, o hasta ahora si es `nil`. Pide sesión.
    func markRead(upTo id: Announcement.ID?) async throws

    /// Cuenta que la persona abrió el aviso (una vez por cuenta). Alimenta las estadísticas del panel.
    func markOpened(id: Announcement.ID) async throws
}
