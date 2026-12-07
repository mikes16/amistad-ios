import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Messages`.
struct MessagesResponse: Decodable, Sendable {
    let messages: PageDTO<MessageDTO>
}

struct MessageDTO: Decodable, Sendable {
    let id: String
    let title: String
    let kind: String
    let thumbnailUrl: String?
    let durationSeconds: Int?
    let publishedAt: Date?
    let url: String
    let youtubeVideoId: String

    func toDomain() -> MessageSummary {
        MessageSummary(
            id: id,
            title: title,
            kind: MessageKind(apiValue: kind),
            thumbnailUrl: thumbnailUrl,
            durationSeconds: durationSeconds,
            publishedAt: publishedAt,
            url: url,
            youtubeVideoId: youtubeVideoId
        )
    }
}
