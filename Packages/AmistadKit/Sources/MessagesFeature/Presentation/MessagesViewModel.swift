import AmistadCore
import Foundation
import Observation

/// La pestaña Mensajes: mensajes o alabanza, buscar por texto y la página que sigue al llegar al final.
///
/// Buscar espera un momento después de la última tecla (`searchDelay`) y cancela la búsqueda anterior; una
/// respuesta vieja que llega tarde no pisa la nueva, y cancelar una búsqueda no es un error. Al cambiar de tipo o
/// de texto, lo de antes deja de verse (se ve cargando, y si falla, el error con «Reintentar»).
///
/// Una lista que ya llegó no se refresca sola: solo al jalar para refrescar, al cambiar de consulta o al reiniciar
/// la app.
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
    /// La carga (su número) cuya página siguiente va en camino. Una de la lista anterior no detiene la de la nueva.
    private var loadingMoreFor: Int?
    private var searchTask: Task<Void, Never>?
    /// Cada carga lleva su número: la respuesta de una carga anterior no se muestra.
    private var loads = 0
    /// Las cargas de la primera página que van en camino. Se lleva aparte del estado: una carga cancelada deja el
    /// estado como estaba (cargando) y no cuenta como hecha.
    private var running = 0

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

    /// Al aparecer. Si la lista ya llegó (con mensajes o vacía), no se pide de nuevo: se queda donde iba. Si no ha
    /// llegado (la carga se canceló o falló), se pide, salvo que ya vaya una en camino.
    public func loadIfNeeded() async {
        guard running == 0 else { return }
        switch state {
        case .loaded, .empty:
            return
        case .loading, .failed:
            await load()
        }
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
        guard loadingMoreFor != loads, let cursor = state.value?.nextCursor else { return }
        let load = loads
        loadingMoreFor = load
        loadMoreFailed = false
        defer {
            if loadingMoreFor == load {
                loadingMoreFor = nil
            }
        }
        do {
            let page = try await repository.messages(after: cursor, kind: kind, search: query)
            guard load == loads else { return }
            state.append(page, after: cursor)
        } catch {
            guard load == loads, !isCancellation(error) else { return }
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
        var late = await fetch(resetting: resetting)
        // Llegó tarde (había una más nueva) y la más nueva se canceló: nadie más va a pedir y la lista se quedaría
        // cargando, con la pantalla a la vista. Se pide de nuevo; solo por una respuesta descartada, así que no hay
        // bucle: cada vuelta necesita otra carga nueva que se cancele.
        while late, running == 0, state.isLoading, !Task.isCancelled {
            late = await fetch(resetting: false)
        }
    }

    /// Pide la primera página. `true` si la respuesta llegó cuando ya había una carga más nueva (no se usa).
    private func fetch(resetting: Bool) async -> Bool {
        loads += 1
        let load = loads
        running += 1
        defer { running -= 1 }
        loadMoreFailed = false
        if resetting {
            state = .loading
        } else {
            state.startLoading()
        }
        do {
            let page = try await repository.messages(after: nil, kind: kind, search: query)
            guard load == loads else { return true }
            state.replace(with: page)
        } catch {
            guard load == loads else { return true }
            // Una carga cancelada (ya viene otra búsqueda, o la pestaña dejó de verse) no es un error.
            guard !isCancellation(error) else { return false }
            state.fail(with: error)
        }
        return false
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
