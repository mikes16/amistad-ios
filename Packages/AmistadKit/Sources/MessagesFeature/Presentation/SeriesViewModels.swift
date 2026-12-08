import AmistadCore
import Foundation
import Observation

/// Las series, de la API, página por página. Las cargas siguen las reglas de `PagedList`: la que se cancela no es
/// un error y se pide al volver; la página que sigue va atada a su lista (refrescar a media página no la detiene).
@MainActor
@Observable
public final class SeriesListViewModel {
    private let repository: any MessagesRepository
    private var list = PagedList<SeriesSummary>()

    public init(repository: any MessagesRepository) {
        self.repository = repository
    }

    public var state: ViewState<PagedItems<SeriesSummary>> { list.state }

    /// La página que seguía no llegó: «No se pudo cargar más · Reintentar».
    public var loadMoreFailed: Bool { list.loadMoreFailed }

    public var hasMore: Bool { list.hasMore }

    /// Al aparecer. Si la lista ya llegó (con series o vacía), al volver a la pantalla se queda donde iba; si no
    /// llegó (la carga se canceló o falló), se pide, salvo que ya vaya una en camino.
    public func loadIfNeeded() async {
        guard list.needsLoad else { return }
        await load()
    }

    /// Pide la primera página y reemplaza lo que había (refrescar).
    public func load() async {
        var again = await fetch()
        // Llegó tarde y la más nueva se canceló: se pide de nuevo (ver `PagedList`).
        while again, !Task.isCancelled {
            again = await fetch()
        }
    }

    public func loadMore() async {
        guard let more = list.beginMore() else { return }
        let result = await Result { try await repository.seriesList(after: more.cursor) }
        list.endMore(more, with: result)
    }

    private func fetch() async -> Bool {
        let load = list.begin(resetting: false)
        let result = await Result { try await repository.seriesList(after: nil) }
        return list.end(load, with: result)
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

    /// «Esta serie todavía no tiene episodios.», si llegó vacía.
    public var emptyText: String? {
        state.value.map { $0.episodes.isEmpty ? "Esta serie todavía no tiene episodios." : nil } ?? nil
    }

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

    /// La serie se pide hasta que llega; después, al volver (o cuando cambia lo visto), solo se vuelven a marcar los
    /// episodios.
    public func loadIfChanged() async {
        guard state.value != nil else {
            await load()
            return
        }
        await mark()
    }

    public func load() async {
        if state.value == nil {
            state.startLoading()
        }
        await mark()
        do {
            state = .loaded(try await repository.series(id: id))
        } catch {
            // Cancelada: no es un error, y como no llegó, al volver se pide de nuevo.
            if state.value == nil, !isCancellation(error) {
                state.fail(with: error)
            }
        }
    }

    /// Lo visto sale del historial del teléfono (sin pedir nada a la red).
    private func mark() async {
        let progress = await history.all()
        finished = Set(progress.filter(\.finished).map(\.messageId))
        started = Set(progress.filter { !$0.finished }.map(\.messageId))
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
