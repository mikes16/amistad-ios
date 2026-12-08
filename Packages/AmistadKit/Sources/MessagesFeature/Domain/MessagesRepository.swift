import AmistadCore
import Foundation

/// Los mensajes del canal y sus series. Todo es público: no depende de la sesión.
public protocol MessagesRepository: Sendable {
    /// Una página de mensajes, del más reciente al más antiguo: de un tipo, con un texto (`search`, `nil` sin
    /// buscar) o de una serie.
    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary>
    /// Un mensaje completo. `not_found` si ya no existe.
    func message(id: MessageSummary.ID) async throws -> MessageDetail
    /// Una serie con sus episodios en el orden de la lista. `not_found` si ya no existe.
    func series(id: Series.ID) async throws -> Series
    /// Una página de series.
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary>
}

/// Un mensaje completo: lo de la lista, su descripción y sus vistas.
public struct MessageDetail: Hashable, Sendable {
    public let summary: MessageSummary
    public let description: String?
    public let views: Int?

    public init(summary: MessageSummary, description: String?, views: Int?) {
        self.summary = summary
        self.description = description
        self.views = views
    }

    public var id: MessageSummary.ID { summary.id }
}

/// Una serie en la lista.
public struct SeriesSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let coverUrl: String?
    public let itemCount: Int

    public init(id: String, title: String, coverUrl: String?, itemCount: Int) {
        self.id = id
        self.title = title
        self.coverUrl = coverUrl
        self.itemCount = itemCount
    }
}

/// Una serie con sus episodios, en el orden de la lista de YouTube.
public struct Series: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let coverUrl: String?
    public let episodes: [MessageSummary]

    public init(id: String, title: String, coverUrl: String?, episodes: [MessageSummary]) {
        self.id = id
        self.title = title
        self.coverUrl = coverUrl
        self.episodes = episodes
    }
}
