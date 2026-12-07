import AmistadCore
import Foundation

/// Lo que Inicio muestra a cualquiera, con o sin sesión.
public struct HomeFeed: Hashable, Sendable {
    public let live: Live
    public let announcements: AnnouncementInbox
    public let messages: Page<MessageSummary>
    public let seriesList: Page<SeriesSummary>
    public let events: Page<EventCard>
    public let groups: Page<GroupSummary>
    public let config: RemoteConfig

    public init(
        live: Live,
        announcements: AnnouncementInbox,
        messages: Page<MessageSummary>,
        seriesList: Page<SeriesSummary>,
        events: Page<EventCard>,
        groups: Page<GroupSummary>,
        config: RemoteConfig
    ) {
        self.live = live
        self.announcements = announcements
        self.messages = messages
        self.seriesList = seriesList
        self.events = events
        self.groups = groups
        self.config = config
    }
}

/// Lo que Inicio agrega con sesión: el saludo y mis registros próximos.
public struct HomeMine: Hashable, Sendable {
    public let me: Me
    public let registrations: [MyRegistration]

    public init(me: Me, registrations: [MyRegistration]) {
        self.me = me
        self.registrations = registrations
    }

    /// Mi próximo evento: confirmado, con sus boletos, o apartado y por pagar. Un evento cancelado no cuenta.
    public var nextRegistration: MyRegistration? {
        registrations.first { ($0.status == .confirmed || $0.status == .pendingPayment) && !$0.event.cancelled }
    }
}

/// Estado de la transmisión en vivo y la próxima reunión general.
public struct Live: Hashable, Sendable {
    public let isLive: Bool
    public let watchUrl: String?
    public let youtubeVideoId: String?
    public let nextGathering: NextGathering?

    public init(isLive: Bool, watchUrl: String?, youtubeVideoId: String?, nextGathering: NextGathering?) {
        self.isLive = isLive
        self.watchUrl = watchUrl
        self.youtubeVideoId = youtubeVideoId
        self.nextGathering = nextGathering
    }
}

public struct NextGathering: Hashable, Sendable {
    public let eventId: String
    public let startsAt: Date
    public let title: LocalizedText

    public init(eventId: String, startsAt: Date, title: LocalizedText) {
        self.eventId = eventId
        self.startsAt = startsAt
        self.title = title
    }
}

/// Una serie de mensajes (una lista de reproducción de YouTube).
public struct SeriesSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let coverUrl: String?
    public let itemCount: Int
    public let youtubePlaylistId: String

    public init(id: String, title: String, coverUrl: String?, itemCount: Int, youtubePlaylistId: String) {
        self.id = id
        self.title = title
        self.coverUrl = coverUrl
        self.itemCount = itemCount
        self.youtubePlaylistId = youtubePlaylistId
    }
}
