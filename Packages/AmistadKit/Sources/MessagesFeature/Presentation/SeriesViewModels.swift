import AmistadCore
import Foundation
import Observation

/// Las series, de la API, página por página.
@MainActor
@Observable
public final class SeriesListViewModel {
    public private(set) var state: ViewState<PagedItems<SeriesSummary>> = .loading
    private let repository: any MessagesRepository
    private var isLoadingMore = false

    public init(repository: any MessagesRepository) {
        self.repository = repository
    }

    public var hasMore: Bool { state.value?.hasMore ?? false }

    public func load() async {
        state.startLoading()
        do {
            state.replace(with: try await repository.seriesList(after: nil))
        } catch {
            state.fail(with: error)
        }
    }

    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let page = try? await repository.seriesList(after: cursor) {
            state.append(page, after: cursor)
        }
    }
}

/// Una serie con sus episodios en orden: cuáles ya se vieron (en este teléfono) y cuál sigue.
@MainActor
@Observable
public final class SeriesViewModel {
    public private(set) var state: ViewState<Series> = .loading
    private var finished: Set<String> = []
    private var started: Set<String> = []
    private let id: Series.ID
    private let repository: any MessagesRepository
    private let history: WatchHistory

    public init(id: Series.ID, repository: any MessagesRepository, history: WatchHistory) {
        self.id = id
        self.repository = repository
        self.history = history
    }

    /// Cambia cuando cambia el historial (se vio algo): los episodios vistos se vuelven a marcar.
    public var reloadKey: Int { history.version }

    public var title: String { state.value?.title ?? "" }

    public var episodes: [EpisodeRow] {
        let next = nextEpisode?.id
        return (state.value?.episodes ?? []).enumerated().map { index, message in
            EpisodeRow(number: index + 1, message: message, watched: finished.contains(message.id), isNext: message.id == next)
        }
    }

    /// El que sigue: el que va a medias, si hay; si no, el primero sin ver después del último visto.
    public var nextEpisode: MessageSummary? {
        let episodes = state.value?.episodes ?? []
        if let inProgress = episodes.first(where: { started.contains($0.id) && !finished.contains($0.id) }) {
            return inProgress
        }
        let after = (episodes.lastIndex { finished.contains($0.id) } ?? -1) + 1
        return episodes[after...].first { !finished.contains($0.id) } ?? episodes.first { !finished.contains($0.id) }
    }

    public func load() async {
        if state.value == nil {
            state.startLoading()
        }
        let progress = await history.all()
        finished = Set(progress.filter(\.finished).map(\.messageId))
        started = Set(progress.filter { !$0.finished }.map(\.messageId))
        do {
            state = .loaded(try await repository.series(id: id))
        } catch {
            if state.value == nil {
                state.fail(with: error)
            }
        }
    }
}

/// Un episodio de una serie.
public struct EpisodeRow: Identifiable, Equatable, Sendable {
    public let number: Int
    public let message: MessageSummary
    public let watched: Bool
    public let isNext: Bool

    public var id: String { message.id }
}
