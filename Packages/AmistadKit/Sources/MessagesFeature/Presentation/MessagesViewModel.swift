import AmistadCore
import Foundation
import Observation

/// La pestaña Mensajes: mensajes o alabanza, buscar por texto y la página que sigue al llegar al final.
///
/// Buscar espera un momento después de la última tecla (`searchDelay`) y cancela la búsqueda anterior; una
/// respuesta vieja que llega tarde no pisa la nueva.
@MainActor
@Observable
public final class MessagesViewModel {
    public private(set) var state: ViewState<PagedItems<MessageSummary>> = .loading
    /// Mensajes o alabanza.
    public private(set) var kind: MessageKind = .message
    /// Lo que se busca, tal como se escribió.
    public private(set) var searchText = ""

    static let searchDelay: Duration = .milliseconds(350)

    private let repository: any MessagesRepository
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private var isLoadingMore = false
    private var searchTask: Task<Void, Never>?
    /// Cada carga lleva su número: la respuesta de una carga anterior no se muestra.
    private var loads = 0

    /// - Parameters:
    ///   - now: la hora de ahora; las pruebas la fijan.
    ///   - sleep: la espera antes de buscar; las pruebas la controlan.
    public init(
        repository: any MessagesRepository,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.repository = repository
        self.now = now
        self.sleep = sleep
    }

    /// Los mensajes con sus textos listos.
    public var rows: [MessageRow] {
        let now = now()
        return (state.value?.items ?? []).map { MessageRow($0, now: now) }
    }

    /// Hay más que pedir al llegar al final.
    public var hasMore: Bool { state.value?.hasMore ?? false }

    /// Lo que se dice si no hay nada.
    public var emptyText: String {
        if let query { return "No encontramos nada con «\(query)»." }
        return kind == .worship ? "Todavía no hay alabanza" : "Todavía no hay mensajes"
    }

    /// Pide la primera página y reemplaza lo que había.
    public func load() async {
        searchTask?.cancel()
        await reload()
    }

    /// Mensajes o alabanza: vuelve a pedir.
    public func select(_ kind: MessageKind) async {
        guard kind != self.kind else { return }
        self.kind = kind
        await load()
    }

    /// Cambió el texto: busca después de un momento, y cancela lo que se estaba por buscar.
    public func searchChanged(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        searchTask?.cancel()
        let sleep = sleep
        searchTask = Task { [weak self] in
            do {
                try await sleep(Self.searchDelay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await self?.reload()
        }
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía; al volver a llegar al final lo intenta de nuevo.
    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        let load = loads
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let page = try? await repository.messages(after: cursor, kind: kind, search: query), load == loads {
            state.append(page, after: cursor)
        }
    }

    /// El texto que se busca, sin espacios de más; `nil` si no hay.
    private var query: String? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func reload() async {
        loads += 1
        let load = loads
        state.startLoading()
        do {
            let page = try await repository.messages(after: nil, kind: kind, search: query)
            guard load == loads else { return }
            state.replace(with: page)
        } catch {
            guard load == loads else { return }
            state.fail(with: error)
        }
    }
}

/// Un mensaje en una lista.
public struct MessageRow: Identifiable, Equatable, Sendable {
    public let message: MessageSummary
    public let title: String
    public let thumbnailURL: URL?
    /// «42 min · hace 2 días».
    public let detail: String

    public var id: String { message.id }

    init(_ message: MessageSummary, now: Date) {
        self.message = message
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
    }
}
