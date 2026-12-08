import AmistadCore
import Foundation
import Observation

/// La pestaña Mensajes: mensajes o alabanza, buscar por texto y la página que sigue al llegar al final.
///
/// Buscar espera un momento después de la última tecla (`searchDelay`) y cancela la búsqueda anterior; una
/// respuesta vieja que llega tarde no pisa la nueva, y cancelar una búsqueda no es un error. Al cambiar de tipo o
/// de texto, lo de antes deja de verse (se ve cargando, y si falla, el error con «Reintentar»).
@MainActor
@Observable
public final class MessagesViewModel {
    public private(set) var state: ViewState<PagedItems<MessageSummary>> = .loading
    /// Mensajes o alabanza.
    public private(set) var kind: MessageKind = .message
    /// Lo que se busca, tal como se escribió.
    public private(set) var searchText = ""
    /// La página que seguía no llegó: el final de la lista dice «No se pudo cargar más · Reintentar».
    public private(set) var loadMoreFailed = false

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

    /// La primera vez que se ve. Al volver a la pantalla (de un mensaje) no se pide de nuevo: se queda donde iba.
    public func loadIfNeeded() async {
        guard state.value == nil, !state.isLoading || loads == 0 else { return }
        await load()
    }

    /// Pide la primera página y reemplaza lo que había (refrescar).
    public func load() async {
        searchTask?.cancel()
        await reload(resetting: false)
    }

    /// Mensajes o alabanza: lo de antes deja de verse y se vuelve a pedir.
    public func select(_ kind: MessageKind) async {
        guard kind != self.kind else { return }
        self.kind = kind
        searchTask?.cancel()
        await reload(resetting: true)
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
            await self?.reload(resetting: true)
        }
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía; al volver a llegar al final lo intenta de nuevo.
    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        let load = loads
        isLoadingMore = true
        loadMoreFailed = false
        defer { isLoadingMore = false }
        do {
            let page = try await repository.messages(after: cursor, kind: kind, search: query)
            guard load == loads else { return }
            state.append(page, after: cursor)
        } catch {
            guard load == loads, !Self.isCancellation(error) else { return }
            loadMoreFailed = true
        }
    }

    /// El texto que se busca, sin espacios de más; `nil` si no hay.
    private var query: String? {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// - Parameter resetting: otra consulta (otro tipo u otro texto): lo de antes deja de verse.
    private func reload(resetting: Bool) async {
        loads += 1
        let load = loads
        loadMoreFailed = false
        if resetting {
            state = .loading
        } else {
            state.startLoading()
        }
        do {
            let page = try await repository.messages(after: nil, kind: kind, search: query)
            guard load == loads else { return }
            state.replace(with: page)
        } catch {
            // Una búsqueda cancelada (ya viene otra) no es un error.
            guard load == loads, !Self.isCancellation(error) else { return }
            state.fail(with: error)
        }
    }

    /// Lo que lanza una petición cancelada: `CancellationError`, `URLError.cancelled` de `URLSession`, o cualquier
    /// error si la tarea ya se canceló (el cliente de la API envuelve el de `URLSession` como `APIError.transport`).
    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return Task.isCancelled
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
