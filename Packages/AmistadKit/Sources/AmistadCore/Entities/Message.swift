import Foundation

public enum MessageKind: String, Sendable {
    case message, worship, unknown

    public init(apiValue: String) {
        self = MessageKind(rawValue: apiValue) ?? .unknown
    }
}

/// Un video del canal: mensaje o alabanza. Lo usan Inicio y Mensajes.
public struct MessageSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let kind: MessageKind
    public let thumbnailUrl: String?
    public let durationSeconds: Int?
    public let publishedAt: Date?
    public let url: String
    public let youtubeVideoId: String

    public init(
        id: String,
        title: String,
        kind: MessageKind,
        thumbnailUrl: String?,
        durationSeconds: Int?,
        publishedAt: Date?,
        url: String,
        youtubeVideoId: String
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.thumbnailUrl = thumbnailUrl
        self.durationSeconds = durationSeconds
        self.publishedAt = publishedAt
        self.url = url
        self.youtubeVideoId = youtubeVideoId
    }
}
