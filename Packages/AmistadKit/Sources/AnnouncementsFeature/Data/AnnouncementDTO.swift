import AmistadAPI
import AmistadCore
import Foundation

// Respuestas de las operaciones del buzón, con la forma exacta de cada una. Son internas.

/// Respuesta de `Announcements`.
struct AnnouncementsResponse: Decodable, Sendable {
    let announcements: AnnouncementInboxDTO
}

/// Respuesta de `Announcement`.
struct AnnouncementResponse: Decodable, Sendable {
    let announcement: AnnouncementDTO
}

/// Respuesta de `MarkAnnouncementsRead`.
struct MarkAnnouncementsReadResponse: Decodable, Sendable {
    let markAnnouncementsRead: ReadStateDTO

    struct ReadStateDTO: Decodable, Sendable {
        let lastReadAt: Date
        let unreadCount: Int
    }
}

/// Respuesta de `MarkAnnouncementOpened`.
struct MarkAnnouncementOpenedResponse: Decodable, Sendable {
    let markAnnouncementOpened: Bool
}

struct AnnouncementInboxDTO: Decodable, Sendable {
    let unreadCount: Int?
    let nodes: [AnnouncementDTO]
    let pageInfo: PageInfoDTO

    func toDomain() -> AnnouncementInbox {
        AnnouncementInbox(nodes: nodes.map { $0.toDomain() }, pageInfo: pageInfo.toDomain(), unreadCount: unreadCount)
    }
}

struct AnnouncementDTO: Decodable, Sendable {
    let id: String
    let title: LocalizedTextDTO
    let body: LocalizedTextDTO
    let categoryId: String?
    let categoryName: LocalizedTextDTO?
    let eventId: String?
    let link: String
    let read: Bool?
    let sentAt: Date

    func toDomain() -> Announcement {
        Announcement(
            id: id,
            title: title.toDomain(),
            body: body.toDomain(),
            categoryId: categoryId,
            categoryName: categoryName?.toDomain(),
            eventId: eventId,
            link: link,
            read: read,
            sentAt: sentAt
        )
    }
}
