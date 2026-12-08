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

/// Respuesta de `Message`.
struct MessageResponse: Decodable, Sendable {
    let message: MessageDetailDTO
}

struct MessageDetailDTO: Decodable, Sendable {
    let id: String
    let title: String
    let kind: String
    let thumbnailUrl: String?
    let durationSeconds: Int?
    let publishedAt: Date?
    let url: String
    let youtubeVideoId: String
    let description: String?
    let views: Double?

    func toDomain() -> MessageDetail {
        MessageDetail(
            summary: MessageDTO(
                id: id, title: title, kind: kind, thumbnailUrl: thumbnailUrl, durationSeconds: durationSeconds,
                publishedAt: publishedAt, url: url, youtubeVideoId: youtubeVideoId
            ).toDomain(),
            description: description?.isEmpty == false ? description : nil,
            views: views.map { Int($0) }
        )
    }
}

/// Respuesta de `Series`.
struct SeriesResponse: Decodable, Sendable {
    let series: SeriesDTO

    struct SeriesDTO: Decodable, Sendable {
        let id: String
        let title: String
        let coverUrl: String?
        let episodes: [MessageDTO]

        func toDomain() -> Series {
            Series(id: id, title: title, coverUrl: coverUrl, episodes: episodes.map { $0.toDomain() })
        }
    }
}

/// Respuesta de `SeriesList`.
struct SeriesListResponse: Decodable, Sendable {
    let seriesList: PageDTO<SeriesSummaryDTO>

    struct SeriesSummaryDTO: Decodable, Sendable {
        let id: String
        let title: String
        let coverUrl: String?
        let itemCount: Int

        func toDomain() -> SeriesSummary {
            SeriesSummary(id: id, title: title, coverUrl: coverUrl, itemCount: itemCount)
        }
    }
}
