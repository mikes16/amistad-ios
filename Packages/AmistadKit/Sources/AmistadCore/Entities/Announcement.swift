import Foundation

/// Un aviso enviado, como se ve en el buzón. Lo usan Inicio y Avisos.
public struct Announcement: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let body: LocalizedText
    public let categoryId: String?
    public let categoryName: LocalizedText?
    public let eventId: String?
    /// Dirección web del aviso: la misma que trae la notificación.
    public let link: String
    /// `nil` sin sesión.
    public let read: Bool?
    public let sentAt: Date

    public init(
        id: String,
        title: LocalizedText,
        body: LocalizedText,
        categoryId: String?,
        categoryName: LocalizedText?,
        eventId: String?,
        link: String,
        read: Bool?,
        sentAt: Date
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.categoryId = categoryId
        self.categoryName = categoryName
        self.eventId = eventId
        self.link = link
        self.read = read
        self.sentAt = sentAt
    }
}

/// El buzón: avisos del más nuevo al más viejo.
public struct AnnouncementInbox: Hashable, Sendable {
    public let nodes: [Announcement]
    public let pageInfo: PageInfo
    /// `nil` sin sesión.
    public let unreadCount: Int?

    public init(nodes: [Announcement], pageInfo: PageInfo, unreadCount: Int?) {
        self.nodes = nodes
        self.pageInfo = pageInfo
        self.unreadCount = unreadCount
    }

    public var page: Page<Announcement> {
        Page(nodes: nodes, pageInfo: pageInfo)
    }
}
