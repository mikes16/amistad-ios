import AmistadCore
import Foundation
import Observation

/// Los mensajes del canal, del más reciente al más antiguo.
@MainActor
@Observable
public final class MessagesViewModel {
    public private(set) var state: ViewState<PagedItems<MessageSummary>> = .loading

    private let repository: any MessagesRepository
    private let now: @Sendable () -> Date
    private var isLoadingMore = false

    public init(repository: any MessagesRepository, now: @escaping @Sendable () -> Date = { Date() }) {
        self.repository = repository
        self.now = now
    }

    /// Los mensajes con sus textos listos.
    public var rows: [MessageRow] {
        let now = now()
        return (state.value?.items ?? []).map { MessageRow($0, now: now) }
    }

    /// Hay más mensajes que pedir al llegar al final.
    public var hasMore: Bool { state.value?.hasMore ?? false }

    /// Pide la primera página y reemplaza lo que había.
    public func load() async {
        state.startLoading()
        do {
            state.replace(with: try await repository.messages(after: nil, kind: .message))
        } catch {
            state.fail(with: error)
        }
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía; al volver a llegar al final lo intenta de nuevo.
    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let page = try? await repository.messages(after: cursor, kind: .message) {
            state.append(page, after: cursor)
        }
    }
}

/// Un mensaje en la lista.
public struct MessageRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let thumbnailURL: URL?
    /// «42 min · hace 2 días».
    public let detail: String
    /// Se abre en YouTube.
    public let url: URL?

    init(_ message: MessageSummary, now: Date) {
        id = message.id
        title = message.title
        thumbnailURL = webURL(message.thumbnailUrl)
        var parts: [String] = []
        if let seconds = message.durationSeconds {
            parts.append(Fmt.duration(seconds: seconds))
        }
        if let published = message.publishedAt {
            parts.append(Fmt.relative(published, now: now))
        }
        detail = parts.joined(separator: " · ")
        url = webURL(message.url)
    }
}
