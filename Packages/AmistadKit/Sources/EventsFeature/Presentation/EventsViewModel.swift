import AmistadCore
import Foundation
import Observation

/// Los eventos que vienen, del más próximo al más lejano.
@MainActor
@Observable
public final class EventsViewModel {
    public private(set) var state: ViewState<PagedItems<EventCard>> = .loading

    private let repository: any EventsRepository
    private let now: @Sendable () -> Date
    private var isLoadingMore = false

    public init(repository: any EventsRepository, now: @escaping @Sendable () -> Date = { Date() }) {
        self.repository = repository
        self.now = now
    }

    /// Hay más eventos que pedir al llegar al final.
    public var hasMore: Bool { state.value?.hasMore ?? false }

    /// Pide la primera página y reemplaza lo que había.
    public func load() async {
        state.startLoading()
        do {
            state.replace(with: try await repository.events(after: nil, from: CalendarDay(now())))
        } catch {
            // Cancelada: no es un error ni cuenta como hecha (al volver se pide de nuevo).
            if !isCancellation(error) { state.fail(with: error) }
        }
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía; al volver a llegar al final lo intenta de nuevo.
    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let page = try? await repository.events(after: cursor, from: CalendarDay(now())) {
            state.append(page, after: cursor)
        }
    }
}
