import AmistadCore
import Foundation

/// Los mensajes sin red, para vistas previas y pruebas.
public actor FakeMessagesRepository: MessagesRepository {
    private var all: [MessageSummary]
    private let seriesById: [Series.ID: Series]
    private let pageSize: Int
    private var error: AppError?

    /// Lo que se pidió, en orden.
    public private(set) var requests: [(cursor: String?, kind: MessageKind, search: String?)] = []
    public private(set) var messageRequests: [MessageSummary.ID] = []
    public private(set) var seriesRequests: [Series.ID] = []
    /// Los cursores con que se pidieron las series (`nil`: la primera página).
    public private(set) var seriesListRequests: [String?] = []

    /// - Parameters:
    ///   - series: las series que se pueden pedir.
    ///   - failing: si es `true`, todo falla sin conexión.
    public init(
        messages: [MessageSummary] = MessageSummary.samples,
        series: [Series] = [],
        pageSize: Int = 20,
        failing: Bool = false
    ) {
        all = messages
        seriesById = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: AppError?) {
        self.error = error
    }

    /// Quita un mensaje, como si ya no existiera en la API.
    public func remove(_ id: MessageSummary.ID) {
        all.removeAll { $0.id == id }
    }

    /// Busca en el título, sin importar mayúsculas.
    public func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        requests.append((cursor, kind, search))
        if let error { throw error }
        let found = all.filter { message in
            message.kind == kind && (search.map { message.title.localizedCaseInsensitiveContains($0) } ?? true)
        }
        return Page(slicing: found, first: pageSize, after: cursor)
    }

    public func message(id: MessageSummary.ID) async throws -> MessageDetail {
        messageRequests.append(id)
        if let error { throw error }
        guard let message = all.first(where: { $0.id == id }) else { throw AppError(.failed, code: "not_found") }
        return MessageDetail(summary: message, description: "Del domingo. Notas en https://somosamistad.org/notas.", views: 1234)
    }

    public func series(id: Series.ID) async throws -> Series {
        seriesRequests.append(id)
        if let error { throw error }
        guard let series = seriesById[id] else { throw AppError(.failed, code: "not_found") }
        return series
    }

    public func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> {
        seriesListRequests.append(cursor)
        if let error { throw error }
        let summaries = seriesById.values.sorted { $0.id < $1.id }.map {
            SeriesSummary(id: $0.id, title: $0.title, coverUrl: $0.coverUrl, itemCount: $0.episodes.count)
        }
        return Page(slicing: summaries, first: pageSize, after: cursor)
    }
}

public extension MessagesViewModel {
    static func preview(_ scenario: PreviewScenario = .samples) -> MessagesViewModel {
        let repository = FakeMessagesRepository(
            messages: scenario == .empty ? [] : MessageSummary.samples,
            failing: scenario == .offline
        )
        return MessagesViewModel(repository: repository, now: { Sample.now })
    }
}

/// El avance de «Seguir viendo» en memoria. Para vistas previas y pruebas.
public actor MemoryWatchProgressStore: WatchProgressStore {
    public private(set) var saved: SavedWatchProgress?
    public private(set) var saves = 0
    public private(set) var clears = 0

    /// - Parameter owner: de quién es lo guardado (`nil`, de «nadie»).
    public init(entries: [WatchProgress] = [], owner: String? = nil) {
        saved = entries.isEmpty && owner == nil ? nil : SavedWatchProgress(owner: owner, entries: entries)
    }

    public var entries: [WatchProgress] { saved?.entries ?? [] }

    public func load() async -> SavedWatchProgress? { saved }

    public func save(_ saved: SavedWatchProgress) async {
        saves += 1
        self.saved = saved
    }

    public func clear() async {
        clears += 1
        saved = nil
    }
}

public extension Series {
    /// Una serie de ejemplo con los mensajes de ejemplo.
    static let sample = Series(id: "se_1", title: "Fe en lo cotidiano", coverUrl: nil, episodes: MessageSummary.samples.filter { $0.kind == .message })
}

@MainActor
public extension WatchHistory {
    /// Un historial de ejemplo: el primer mensaje a medias.
    static func preview() -> WatchHistory {
        let first = MessageSummary.samples[0]
        let store = MemoryWatchProgressStore(entries: [
            WatchProgress(messageId: first.id, seconds: 900, duration: first.durationSeconds.map(Double.init), watchedAt: Sample.now, finished: false),
        ])
        return WatchHistory(store: store, session: FixedSession(isSignedIn: false), now: { Sample.now })
    }
}

public extension ContinueWatchingViewModel {
    static func preview() -> ContinueWatchingViewModel {
        ContinueWatchingViewModel(repository: FakeMessagesRepository(), history: .preview())
    }
}

public extension MessageViewModel {
    static func preview() -> MessageViewModel {
        let message = MessageSummary.samples[0]
        return MessageViewModel(messageId: message.id, summary: message, repository: FakeMessagesRepository(), history: .preview(), now: { Sample.now })
    }
}

public extension SeriesViewModel {
    static func preview() -> SeriesViewModel {
        SeriesViewModel(id: Series.sample.id, repository: FakeMessagesRepository(series: [.sample]), history: .preview())
    }
}

public extension SeriesListViewModel {
    static func preview() -> SeriesListViewModel {
        SeriesListViewModel(repository: FakeMessagesRepository(series: [.sample]))
    }
}
