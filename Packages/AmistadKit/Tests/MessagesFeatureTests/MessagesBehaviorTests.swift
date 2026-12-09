import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import MessagesFeature

/// Mensajes donde la primera búsqueda tarda y, si la cancelan, falla como el repositorio real: `URLSession` lanza
/// `URLError.cancelled` y el cliente lo envuelve como `APIError.transport` (que la app leería como «Sin conexión»).
private actor CancellableMessages: MessagesRepository {
    private(set) var calls = 0
    let all: [MessageSummary]

    init(_ all: [MessageSummary]) {
        self.all = all
    }

    /// La primera búsqueda tarda y, si la cancelan, falla con `APIError.transport(URLError(.cancelled))`.
    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        calls += 1
        if calls == 2 {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                throw APIError.transport(URLError(.cancelled))
            }
        }
        return Page(slicing: all.filter { search == nil || $0.title.localizedCaseInsensitiveContains(search!) }, first: 20, after: cursor)
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail { throw AppError(.failed, code: "not_found") }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> { throw AppError(.failed) }
}

/// Un repositorio que, en lo que se le diga (`slow`), tarda y, si cancelan la tarea que lo espera, falla como el
/// real (`APIError.transport(URLError(.cancelled))`). Lo demás contesta de inmediato. Nada espera más de 30 s.
private actor Slow: MessagesRepository {
    enum Call: Hashable {
        case list, nextPage, detail, series, seriesList, seriesNextPage
    }

    private(set) var calls: [Call] = []
    private var slow: Set<Call>
    private var failure: AppError?
    let all: [MessageSummary]
    let seriesById: [Series.ID: Series]

    init(_ all: [MessageSummary] = [], series: [Series] = [], slow: Set<Call> = []) {
        self.all = all
        seriesById = Dictionary(series.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.slow = slow
    }

    func setSlow(_ calls: Set<Call>) { slow = calls }
    func setFailure(_ error: AppError?) { failure = error }
    func count(_ call: Call) -> Int { calls.filter { $0 == call }.count }

    private func answer(_ call: Call) async throws {
        calls.append(call)
        if slow.contains(call) {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                throw APIError.transport(URLError(.cancelled))
            }
        }
        if let failure { throw failure }
    }

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        try await answer(cursor == nil ? .list : .nextPage)
        return Page(slicing: all.filter { $0.kind == kind }, first: 2, after: cursor)
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail {
        try await answer(.detail)
        guard let found = all.first(where: { $0.id == id }) else { throw AppError(.failed, code: "not_found") }
        return MessageDetail(summary: found, description: "Del domingo.", views: 10)
    }

    func series(id: Series.ID) async throws -> Series {
        try await answer(.series)
        guard let series = seriesById[id] else { throw AppError(.failed, code: "not_found") }
        return series
    }

    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> {
        try await answer(cursor == nil ? .seriesList : .seriesNextPage)
        let summaries = seriesById.values.sorted { $0.id < $1.id }.map {
            SeriesSummary(id: $0.id, title: $0.title, coverUrl: nil, itemCount: $0.episodes.count)
        }
        return Page(slicing: summaries, first: 2, after: cursor)
    }
}

/// La primera página: la primera petición la suelta la prueba (`first`, si `held`), la segunda tarda (si `slow`; y
/// si la cancelan falla como la real) y las demás contestan de inmediato. La página que sigue de mensajes la suelta
/// la prueba (`nextMessages`); la de alabanza también (`nextWorship`) si `heldWorship`.
private actor Staggered: MessagesRepository {
    let first = Gate<Page<MessageSummary>>()
    let nextMessages = Gate<Page<MessageSummary>>()
    let nextWorship = Gate<Page<MessageSummary>>()
    private(set) var firstPages = 0
    private(set) var worshipPages = 0
    let all: [MessageSummary]
    private let held: Bool
    private let slow: Bool
    private let heldWorship: Bool

    init(_ all: [MessageSummary], held: Bool = true, slow: Bool = true, heldWorship: Bool = false) {
        self.all = all
        self.held = held
        self.slow = slow
        self.heldWorship = heldWorship
    }

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        if let cursor {
            if kind == .message { return try await nextMessages.wait() }
            worshipPages += 1
            if heldWorship { return try await nextWorship.wait() }
            return Page(slicing: all.filter { $0.kind == kind }, first: 2, after: cursor)
        }
        firstPages += 1
        if firstPages == 1, held { return try await first.wait() }
        if firstPages == 2, slow {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                throw APIError.transport(URLError(.cancelled))
            }
        }
        return Page(slicing: all.filter { $0.kind == kind }, first: 2, after: nil)
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail { throw AppError(.failed) }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> { throw AppError(.failed) }
}

/// Las series: la primera petición la suelta la prueba, la segunda tarda (y si la cancelan falla como la real) y
/// las demás contestan de inmediato.
private actor HeldSeriesList: MessagesRepository {
    let first = Gate<Page<SeriesSummary>>()
    private(set) var firstPages = 0
    let summaries: [SeriesSummary]

    init(_ all: [Series]) {
        summaries = all.map { SeriesSummary(id: $0.id, title: $0.title, coverUrl: nil, itemCount: $0.episodes.count) }
    }

    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> {
        firstPages += 1
        if firstPages == 1 { return try await first.wait() }
        if firstPages == 2 {
            do {
                try await Task.sleep(for: .seconds(30))
            } catch {
                throw APIError.transport(URLError(.cancelled))
            }
        }
        return Page(slicing: summaries, first: 2, after: cursor)
    }

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> { throw AppError(.failed) }
    func message(id: MessageSummary.ID) async throws -> MessageDetail { throw AppError(.failed) }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
}

/// Mensajes completos: la primera petición la suelta la prueba; las demás contestan de inmediato.
private actor FirstHeld: MessagesRepository {
    let gate = Gate<MessageDetail>()
    private var calls = 0
    let all: [MessageSummary]

    init(_ all: [MessageSummary]) {
        self.all = all
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail {
        calls += 1
        if calls == 1 { return try await gate.wait() }
        guard let found = all.first(where: { $0.id == id }) else { throw AppError(.failed, code: "not_found") }
        return MessageDetail(summary: found, description: nil, views: nil)
    }

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> { throw AppError(.failed) }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> { throw AppError(.failed) }
}

/// Espera (con tope) a que se cumpla algo que pasa en otra tarea; si no, la prueba falla.
@MainActor
private func eventually(_ what: Comment, _ condition: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    let deadline = ContinuousClock.now + .seconds(10)
    while !(await condition()) {
        if ContinuousClock.now > deadline {
            Issue.record("No pasó: \(what)", sourceLocation: sourceLocation)
            return
        }
        await Task.yield()
    }
}

/// Le da tiempo a otra tarea de hacer lo que haría (para comprobar que no lo hizo).
private func settle() async {
    for _ in 0 ..< 200 { await Task.yield() }
}

/// Mensajes cuyas respuestas suelta la prueba.
private struct Held: MessagesRepository {
    let pages = Gate<Page<MessageSummary>>()
    let details = Gate<MessageDetail>()
    let fallback: [MessageSummary]

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        try await pages.wait()
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail { try await details.wait() }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> { throw AppError(.failed) }
}

@MainActor
@Suite("Mensajes: la lista al cambiar de consulta")
struct MessagesQueryTests {
    private let all = [message("m_1", "Fe en lo cotidiano"), message("m_2", "Esperanza"), message("w_1", "Cantos", kind: .worship)]

    @Test func changingTheKindDropsWhatWasShownAndSaysWhyIfItFails() async {
        let repository = FakeMessagesRepository(messages: all)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.load()
        await repository.setFailure(AppError(.offline))

        await model.select(.worship)

        #expect(model.state.value == nil, "Ya no se ven los mensajes como si fueran alabanza")
        #expect(model.state.error?.reason == .offline, "Con «Reintentar»")
        await repository.setFailure(nil)
        await model.load()
        #expect(model.rows.map(\.id) == ["w_1"])
    }

    @Test func whileTheNewOneArrivesItIsLoading() async {
        let held = Held(fallback: all)
        let model = MessagesViewModel(repository: held, now: { Sample.now }, sleep: { _ in })
        let first = Task { await model.load() }
        await held.pages.requested()
        await held.pages.answer(Page(nodes: all, pageInfo: .last))
        await first.value

        let second = Task { await model.select(.worship) }
        await held.pages.requested()
        #expect(model.state == .loading)
        await held.pages.answer(Page(nodes: [all[2]], pageInfo: .last))
        await second.value
        #expect(model.rows.map(\.id) == ["w_1"])
    }

    @Test func aCancelledSearchIsNotAnError() async {
        let repository = CancellableMessages(all)
        let sleeps = Gate<Void>()
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in try await sleeps.wait() })
        await model.load()

        // La búsqueda sale a la red (y tarda); otra la cancela y espera su turno.
        model.searchChanged("fe")
        await sleeps.requested()
        await sleeps.answer(())
        for _ in 0 ..< 50 { await Task.yield() }
        #expect(await repository.calls == 2)
        model.searchChanged("esperanza")
        await sleeps.requested()
        for _ in 0 ..< 100 { await Task.yield() }

        #expect(model.state == .loading, "Cancelar no es un error: sigue cargando")
        await sleeps.answer(())
        for _ in 0 ..< 100 { await Task.yield() }
        #expect(model.rows.map(\.id) == ["m_2"])
    }

    @Test func whatCountsAsCancelling() {
        #expect(isCancellation(CancellationError()))
        #expect(isCancellation(URLError(.cancelled)), "Lo que lanza `URLSession` al cancelar")
        #expect(!isCancellation(URLError(.notConnectedToInternet)))
        #expect(!isCancellation(AppError(.offline)))
    }

    @Test func anOldErrorOrPageDoesNotTouchTheNewList() async {
        let held = Held(fallback: all)
        let model = MessagesViewModel(repository: held, now: { Sample.now }, sleep: { _ in })
        let first = Task { await model.load() }
        await held.pages.requested()
        await held.pages.answer(Page(nodes: [all[0]], pageInfo: PageInfo(endCursor: "c_1", hasNextPage: true)))
        await first.value

        // Pide la página que sigue y, mientras, cambia a alabanza. La lista nueva sigue con el mismo cursor
        // (los cursores pueden coincidir entre listas, p. ej. si son posiciones).
        let more = Task { await model.loadMore() }
        await held.pages.requested()
        let change = Task { await model.select(.worship) }
        await held.pages.requested(2)
        await held.pages.answerNewest(Page(nodes: [all[2]], pageInfo: PageInfo(endCursor: "c_1", hasNextPage: true)))
        await change.value
        await held.pages.answer(Page(nodes: [all[1]], pageInfo: .last))
        await more.value
        #expect(model.rows.map(\.id) == ["w_1"], "La página de mensajes no se agrega a la alabanza")
        #expect(!model.loadMoreFailed)

        // Un error de una carga vieja tampoco: la búsqueda nueva no encontró nada, y eso es lo que se dice.
        let refresh = Task { await model.load() }
        await held.pages.requested()
        let other = Task { await model.select(.message) }
        await held.pages.requested(2)
        await held.pages.answerNewest(Page(nodes: [], pageInfo: .last))
        await other.value
        await held.pages.fail(AppError(.offline))
        await refresh.value
        #expect(model.state == .empty, "No «Sin conexión» por una carga que ya no cuenta")
    }

    @Test func theNextPageKeepsTheKindAndAFailedPageSaysSo() async {
        let worship = (1 ... 3).map { message("w_\($0)", kind: .worship) }
        let repository = FakeMessagesRepository(messages: worship, pageSize: 2)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.select(.worship)
        await repository.setFailure(AppError(.offline))
        await model.loadMore()
        #expect(model.loadMoreFailed, "«No se pudo cargar más · Reintentar»")
        await repository.setFailure(nil)
        await model.loadMore()
        #expect(!model.loadMoreFailed)
        #expect(model.rows.map(\.id) == ["w_1", "w_2", "w_3"])
        #expect(await repository.requests.map(\.kind) == [.worship, .worship, .worship])
    }

    @Test func comingBackDoesNotReloadFromTheFirstPage() async {
        let repository = FakeMessagesRepository(messages: (1 ... 3).map { message("m_\($0)") }, pageSize: 2)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.loadIfNeeded()
        await model.loadMore()
        await model.loadIfNeeded()
        #expect(model.rows.count == 3)
        #expect(await repository.requests.count == 2)

        // Una lista que llegó vacía también llegó.
        let empty = FakeMessagesRepository(messages: [])
        let nothing = MessagesViewModel(repository: empty, now: { Sample.now }, sleep: { _ in })
        await nothing.loadIfNeeded()
        await nothing.loadIfNeeded()
        #expect(nothing.state == .empty)
        #expect(await empty.requests.count == 1)
    }

    @Test func aFirstLoadCancelledByLeavingIsAskedAgainOnReturn() async {
        let repository = Slow(all, slow: [.list])
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        let first = Task { await model.loadIfNeeded() }
        await eventually("se pide la primera página") { await repository.count(.list) == 1 }

        // Mientras va en camino, aparecer otra vez no pide otra.
        let again = Task { await model.loadIfNeeded() }
        await settle()
        #expect(await repository.count(.list) == 1)
        again.cancel()
        await again.value

        // La pestaña se deja antes de que llegue: SwiftUI cancela la tarea.
        first.cancel()
        await first.value
        #expect(model.state == .loading, "Cancelar no es un error")

        await repository.setSlow([])
        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["m_1", "m_2"], "Al volver se pide de nuevo")
    }

    @Test func aFailedListIsAskedAgainOnReturn() async {
        let repository = FakeMessagesRepository(messages: all, failing: true)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.loadIfNeeded()
        #expect(model.state.error?.reason == .offline)
        await repository.setFailure(nil)
        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["m_1", "m_2"])
    }

    @Test func anOldLoadArrivingAfterTheNewOneWasCancelledAsksAgain() async {
        let repository = Staggered(all)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        // Va una carga suelta (la ficha de alabanza); se jala para refrescar y se sale de la pestaña.
        let selecting = Task { await model.select(.worship) }
        await repository.first.requested()
        let refreshing = Task { await model.load() }
        await eventually("se pide el refresco") { await repository.firstPages == 2 }
        refreshing.cancel()
        await refreshing.value

        // Al volver hay una en camino: no se pide otra.
        await model.loadIfNeeded()
        #expect(await repository.firstPages == 2)

        // La que iba en camino llega tarde y se descarta, pero no se queda cargando: se pide de nuevo.
        await repository.first.answer(Page(nodes: [all[2]], pageInfo: .last))
        await selecting.value
        #expect(model.rows.map(\.id) == ["w_1"])
        #expect(await repository.firstPages == 3)
    }

    @Test func anOldLoadArrivingLateOtherwiseAsksNothing() async {
        // La nueva va en camino: ella contesta.
        let onItsWay = Staggered(all)
        let model = MessagesViewModel(repository: onItsWay, now: { Sample.now }, sleep: { _ in })
        let selecting = Task { await model.select(.worship) }
        await onItsWay.first.requested()
        let refreshing = Task { await model.load() }
        await eventually("se pide el refresco") { await onItsWay.firstPages == 2 }
        await onItsWay.first.answer(Page(nodes: [all[2]], pageInfo: .last))
        await selecting.value
        #expect(await onItsWay.firstPages == 2)
        refreshing.cancel()
        await refreshing.value

        // La nueva ya llegó: no hay nada que pedir.
        let arrived = Staggered(all, slow: false)
        let other = MessagesViewModel(repository: arrived, now: { Sample.now }, sleep: { _ in })
        let changing = Task { await other.select(.worship) }
        await arrived.first.requested()
        await other.load()
        await arrived.first.answer(Page(nodes: [all[2]], pageInfo: .last))
        await changing.value
        #expect(other.rows.map(\.id) == ["w_1"])
        #expect(await arrived.firstPages == 2)

        // Las dos se cancelaron (se dejó la pestaña): no se pide nada hasta volver.
        let left = Staggered(all)
        let third = MessagesViewModel(repository: left, now: { Sample.now }, sleep: { _ in })
        let loading = Task { await third.select(.worship) }
        await left.first.requested()
        let refresh = Task { await third.load() }
        await eventually("se pide el refresco") { await left.firstPages == 2 }
        refresh.cancel()
        await refresh.value
        loading.cancel()
        await left.first.answer(Page(nodes: [all[2]], pageInfo: .last))
        await loading.value
        #expect(await left.firstPages == 2)
        await third.loadIfNeeded()
        #expect(third.rows.map(\.id) == ["w_1"])
    }

    @Test func theOldListsNextPageDoesNotHoldTheNewOnes() async {
        let messages = (1 ... 3).map { message("m_\($0)") } + (1 ... 3).map { message("w_\($0)", kind: .worship) }
        let repository = Staggered(messages, held: false, slow: false)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.loadIfNeeded()
        let old = Task { await model.loadMore() }
        await repository.nextMessages.requested()

        await model.select(.worship)
        await model.loadMore()
        #expect(model.rows.map(\.id) == ["w_1", "w_2", "w_3"], "La página de la lista nueva se pide aunque la vieja vaya en camino")

        await repository.nextMessages.answer(Page(nodes: [messages[2]], pageInfo: .last))
        await old.value
        #expect(model.rows.map(\.id) == ["w_1", "w_2", "w_3"])
    }

    @Test func theOldListsNextPageDoesNotReleaseTheNewOnes() async {
        let messages = (1 ... 3).map { message("m_\($0)") } + (1 ... 3).map { message("w_\($0)", kind: .worship) }
        let repository = Staggered(messages, held: false, slow: false, heldWorship: true)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.loadIfNeeded()
        let old = Task { await model.loadMore() }
        await repository.nextMessages.requested()
        await model.select(.worship)
        let new = Task { await model.loadMore() }
        await repository.nextWorship.requested()

        // Termina la de la lista anterior: la de la nueva sigue en camino, y no se pide dos veces.
        await repository.nextMessages.answer(Page(nodes: [messages[2]], pageInfo: .last))
        await old.value
        let again = Task { await model.loadMore() }
        await settle()
        #expect(await repository.worshipPages == 1)

        await repository.nextWorship.answer(Page(nodes: [messages[5]], pageInfo: .last))
        await repository.nextWorship.answer(Page(nodes: [messages[5]], pageInfo: .last))
        await new.value
        await again.value
        #expect(model.rows.map(\.id) == ["w_1", "w_2", "w_3"])
    }

    @Test func refreshingAFailedListAndLeavingIsAskedAgainOnReturn() async {
        let repository = Slow(all)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await repository.setFailure(AppError(.offline))
        await model.loadIfNeeded()
        #expect(model.state.error?.reason == .offline)

        await repository.setFailure(nil)
        await repository.setSlow([.list])
        let refresh = Task { await model.load() }
        await eventually("se refresca") { await repository.count(.list) == 2 }
        refresh.cancel()
        await refresh.value

        await repository.setSlow([])
        await model.loadIfNeeded()
        #expect(model.rows.map(\.id) == ["m_1", "m_2"])
    }

    @Test func cancellingTheNextPageIsNotAFailureAndReloadingClearsTheNotice() async {
        let repository = Slow((1 ... 3).map { message("m_\($0)") })
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.loadIfNeeded()
        await repository.setSlow([.nextPage])
        let more = Task { await model.loadMore() }
        await eventually("se pide la página que sigue") { await repository.count(.nextPage) == 1 }
        more.cancel()
        await more.value
        #expect(!model.loadMoreFailed, "Salir con el indicador a la vista no es que falló")

        await repository.setSlow([])
        await repository.setFailure(AppError(.offline))
        await model.loadMore()
        #expect(model.loadMoreFailed)
        await repository.setFailure(nil)
        await model.load()
        #expect(!model.loadMoreFailed, "Recargar quita el aviso")
    }
}

@MainActor
@Suite("Mensajes: el reproductor y el avance")
struct MessagePlaybackTests {
    private let session = FixedSession(isSignedIn: false)

    private func open(
        _ summary: MessageSummary? = message("m_1"),
        id: String = "m_1",
        repository: any MessagesRepository = FakeMessagesRepository(messages: [message("m_1")]),
        store: MemoryWatchProgressStore = MemoryWatchProgressStore(),
        seriesId: String? = nil
    ) -> (MessageViewModel, WatchHistory) {
        let history = WatchHistory(store: store, session: session, now: { Sample.now })
        return (MessageViewModel(messageId: id, summary: summary, seriesId: seriesId, repository: repository, history: history, now: { Sample.now }), history)
    }

    @Test func aLinkToAMessageThatIsNoLongerThereSaysSo() async {
        // Se retiró o se ocultó: `message(id)` contesta `not_found`. Abierto desde un enlace (sin lo de una lista).
        let store = MemoryWatchProgressStore(entries: [
            WatchProgress(messageId: "m_9", seconds: 100, duration: 2520, watchedAt: Sample.now, finished: false),
        ])
        let (model, history) = open(nil, id: "m_9", store: store)
        await model.load()
        #expect(model.unavailable == "Este mensaje ya no está disponible.")
        #expect(model.state.error == nil, "No es un error")
        #expect(await history.continueWatching().isEmpty, "Sale de «Seguir viendo»")
    }

    @Test func aRetiredMessageOpenedFromAnOldListSaysSoToo() async {
        // La lista que se veía todavía lo traía; al abrirlo, la API contesta `not_found`.
        let summary = message("m_9")
        let (model, history) = open(summary, id: "m_9", repository: FakeMessagesRepository(messages: []))
        await model.load()
        #expect(model.unavailable == "Este mensaje ya no está disponible.")
        #expect(model.state.value?.summary.id == "m_9", "Lo de la lista se queda, con el aviso")
        await model.handle(.playing)
        await model.handle(.time(100))
        await model.disappear()
        #expect(await history.continueWatching().isEmpty, "Su avance ya no se guarda")
    }

    @Test func theSeriesChainGoesOn() async {
        let episodes = [message("m_1"), message("m_2"), message("m_3")]
        let repository = FakeMessagesRepository(messages: episodes, series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)])
        let (first, _) = open(episodes[0], repository: repository, seriesId: "se_1")
        await first.load()
        await first.handle(.playing)
        await first.handle(.ended)
        let next = first.destination(for: try! #require(first.nextEpisode))
        #expect(next == .message(episodes[1], seriesId: "se_1"))

        guard case .message(let second, let seriesId) = next else { return }
        let (model, _) = open(second, id: second.id, repository: repository, seriesId: seriesId)
        await model.load()
        await model.handle(.playing)
        await model.handle(.ended)
        #expect(model.nextEpisode?.id == "m_3", "El tercero también se ofrece")
    }

    @Test func thePlayerStartsWithWhatTheListBrought() async {
        let held = Held(fallback: [])
        let (model, _) = open(repository: held)
        let loading = Task { await model.loadIfNeeded() }
        await held.details.requested()
        #expect(model.playback?.videoId == "yt_m_1", "Sin esperar al mensaje completo")
        await held.details.answer(MessageDetail(summary: message("m_1"), description: nil, views: nil))
        await loading.value
    }

    @Test func whatArrivedIsNotAskedAgainAndWhatDidNotIs() async {
        let episodes = [message("m_1"), message("m_2")]
        let repository = FakeMessagesRepository(messages: episodes, series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)])
        let (model, _) = open(repository: repository, seriesId: "se_1")

        // Sin red: se queda con lo de la lista, y al volver se pide de nuevo.
        await repository.setFailure(AppError(.offline))
        await model.loadIfNeeded()
        #expect(model.description.isEmpty)
        #expect(model.nextEpisodes.isEmpty)
        await repository.setFailure(nil)
        await model.loadIfNeeded()
        #expect(!model.description.isEmpty)
        #expect(model.nextEpisodes.map(\.id) == ["m_2"])
        #expect(await repository.messageRequests.count == 2)
        #expect(await repository.seriesRequests.count == 2)

        // Ya llegó todo: al volver no se pide nada, y el reproductor no se rearma.
        await model.loadIfNeeded()
        #expect(await repository.messageRequests.count == 2)
        #expect(await repository.seriesRequests.count == 2)
        #expect(model.playback?.key == 0)

        // Sin serie, igual: lo que no llegó se pide al volver.
        let (single, _) = open(message("m_2"), id: "m_2", repository: repository)
        await repository.setFailure(AppError(.offline))
        await single.loadIfNeeded()
        await repository.setFailure(nil)
        await single.loadIfNeeded()
        #expect(!single.description.isEmpty)
    }

    @Test func aLoadCancelledByLeavingIsNotAnErrorAndIsAskedAgain() async {
        let repository = Slow([message("m_1")], slow: [.detail])
        let (model, _) = open(nil, repository: repository)
        let first = Task { await model.loadIfNeeded() }
        await eventually("se pide el mensaje") { await repository.count(.detail) == 1 }

        // Mientras va en camino, aparecer otra vez no pide otra.
        let again = Task { await model.loadIfNeeded() }
        await settle()
        #expect(await repository.count(.detail) == 1)
        again.cancel()
        await again.value

        first.cancel()
        await first.value
        #expect(model.state.error == nil, "Cambiar de pestaña no es «Sin conexión»")

        await repository.setSlow([])
        await model.loadIfNeeded()
        #expect(model.title == "Mensaje")
        #expect(model.playback?.videoId == "yt_m_1")
    }

    @Test func aCancelledSeriesIsAskedAgain() async {
        let episodes = [message("m_1"), message("m_2")]
        let repository = Slow(episodes, series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)], slow: [.series])
        let (model, _) = open(repository: repository, seriesId: "se_1")
        let first = Task { await model.loadIfNeeded() }
        await eventually("se pide la serie") { await repository.count(.series) == 1 }
        first.cancel()
        await first.value
        #expect(model.nextEpisodes.isEmpty)

        await repository.setSlow([])
        await model.loadIfNeeded()
        #expect(model.nextEpisodes.map(\.id) == ["m_2"], "«Siguen en la serie» llega al volver")
    }

    @Test func reloadingDoesNotRebuildThePlayer() async {
        let (model, history) = open()
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(500))
        await model.handle(.paused)
        #expect(await history.resumePoint(for: "m_1") == 500, "Ya hay desde dónde retomar")

        await model.load()
        #expect(model.playback == PlaybackRequest(videoId: "yt_m_1", startSeconds: 0, key: 0, paused: false), "El mismo reproductor")
        #expect(model.resumeNote == nil)
    }

    @Test func leavingPausesAndSaves() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(store: store)
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(95))
        await model.handle(.time(100))

        await model.visibilityChanged(false)
        #expect(model.playback?.paused == true, "Se pide la pausa al reproductor")
        #expect(await history.resumePoint(for: "m_1") == 100, "Se guarda dónde iba")
        let saves = await store.saves
        await model.handle(.time(200))
        #expect(await store.saves == saves, "Sin verse ya no cuenta como reproduciendo")

        await model.visibilityChanged(true)
        #expect(model.playback?.paused == false)
        #expect(model.playback?.key == 0, "El mismo reproductor, en pausa: no vuelve a empezar")
    }

    @Test func ifThePauseDidNotArriveSavingGoesOnOnReturn() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(store: store)
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(95))
        await model.visibilityChanged(false)
        await model.visibilityChanged(true)

        // Siguió reproduciendo: al volver a suscribirse repite «reproduciendo», y eso cuenta.
        await model.handle(.playing)
        await model.handle(.time(130))
        #expect(await history.resumePoint(for: "m_1") == 130)
    }

    @Test func whatIsBuiltOutOfSightStartsPaused() async {
        let (model, _) = open()
        await model.visibilityChanged(false)
        await model.load()
        #expect(model.playback?.paused == true)
        await model.visibilityChanged(true)
        #expect(model.playback?.paused == false)
    }

    @Test func goingToTheBackgroundSavesOnlyTheScreenInSight() async {
        let store = MemoryWatchProgressStore()
        let history = WatchHistory(store: store, session: session, now: { Sample.now })
        let repository = FakeMessagesRepository(messages: [message("m_A"), message("m_B")])
        let behind = MessageViewModel(messageId: "m_A", summary: message("m_A"), repository: repository, history: history, now: { Sample.now })
        await behind.load()
        await behind.handle(.playing)
        await behind.handle(.time(600))
        await behind.visibilityChanged(false)

        let inSight = MessageViewModel(messageId: "m_B", summary: message("m_B"), repository: repository, history: history, now: { Sample.now })
        await inSight.load()
        await inSight.handle(.playing)
        await inSight.handle(.time(300))
        await inSight.handle(.time(305))

        let saves = await store.saves
        await behind.movedToBackground()
        #expect(await store.saves == saves, "La que quedó atrás ya guardó al dejar de verse")
        await inSight.movedToBackground()
        #expect(await store.saves == saves + 1)
        #expect(await history.continueWatching().map(\.messageId) == ["m_B", "m_A"])
        #expect(await history.resumePoint(for: "m_B") == 305)
    }

    @Test func goingToTheBackgroundSavesWithoutPausing() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(store: store)
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(95))
        await model.handle(.time(100))

        await model.movedToBackground()
        #expect(await history.resumePoint(for: "m_1") == 100, "Se guarda dónde iba")
        #expect(model.playback?.paused == false, "No se apaga AirPlay: el sistema detiene el audio del teléfono")

        // Con AirPlay sigue reproduciendo y se sigue guardando.
        await model.handle(.time(111))
        #expect(await history.resumePoint(for: "m_1") == 111)
    }

    @Test func savingGoesOnAfterStartingOverOrGoingBack() async {
        let store = MemoryWatchProgressStore()
        let (model, _) = open(store: store)
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(600))
        #expect(await store.saves == 1)

        model.startOver()
        await model.handle(.playing)
        await model.handle(.time(40))
        #expect(await store.saves == 2, "Después de empezar de nuevo sigue guardando")

        // Regresar en el video también.
        await model.handle(.time(300))
        await model.handle(.time(100))
        await model.handle(.time(111))
        #expect(await store.saves == 4)
    }

    @Test func onlyWhilePlayingAndOnlyOncePerState() async {
        let store = MemoryWatchProgressStore()
        let (model, _) = open(store: store)
        await model.load()
        await model.handle(.time(300))
        #expect(await store.saves == 0, "Sin reproducir no se guarda cada tanto")
        await model.handle(.playing)
        await model.handle(.time(400))
        await model.handle(.paused)
        await model.handle(.paused)
        #expect(await store.saves == 2, "Una pausa repetida no vuelve a guardar")
    }

    @Test func playingAgainStopsOfferingTheNextOne() async {
        let episodes = [message("m_1"), message("m_2")]
        let repository = FakeMessagesRepository(messages: episodes, series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)])
        let (model, _) = open(episodes[0], repository: repository, seriesId: "se_1")
        await model.load()
        await model.handle(.playing)
        await model.handle(.ended)
        #expect(model.nextEpisode != nil)
        await model.handle(.playing)
        #expect(model.nextEpisode == nil)
    }

    @Test func aZeroDurationFromThePlayerDoesNotCount() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(message("m_1", duration: nil), store: store)
        await model.load()
        await model.handle(.duration(0))
        await model.handle(.playing)
        await model.handle(.time(59))
        await model.handle(.paused)
        #expect(await history.finishedIds().isEmpty, "Con duración 0, 59 s no serían «casi todo»")
        #expect(await store.entries.first?.duration == 2520, "La del mensaje completo")
    }

    @Test func aMessageOpenedBeforeTheSessionEndedDoesNotWriteAfterIt() async {
        session.isSignedIn = true
        let store = MemoryWatchProgressStore()
        let (model, _) = open(store: store)
        await model.load()
        await model.handle(.playing)
        session.isSignedIn = false
        await model.handle(.time(200))
        await model.disappear()
        #expect(await store.entries.isEmpty)
    }

    @Test func retryingThePlayerRebuildsItWhereItWas() async {
        let (model, _) = open()
        await model.load()
        await model.handle(.time(120))
        model.retryPlayer()
        #expect(model.playback?.key == 0, "Sin error no hay nada que reintentar")
        await model.handle(.failed)
        model.retryPlayer()
        #expect(!model.playerFailed)
        #expect(model.playback == PlaybackRequest(videoId: "yt_m_1", startSeconds: 120, key: 1))

        // Falla otra vez: también se dice.
        await model.handle(.failed)
        #expect(model.playerFailed)
    }

    @Test func retryingBeforeAnythingPlayedKeepsTheResumePoint() async {
        let store = MemoryWatchProgressStore(entries: [WatchProgress(messageId: "m_1", seconds: 1200, duration: 2520, watchedAt: Sample.now, finished: false)])
        let (model, history) = open(store: store)
        await model.load()
        await model.handle(.failed)
        model.retryPlayer()
        #expect(model.playback == PlaybackRequest(videoId: "yt_m_1", startSeconds: 1200, key: 1), "Desde 20:00, no desde 0")
        await model.disappear()
        #expect(await history.resumePoint(for: "m_1") == 1200, "Lo guardado no se pisa")
    }

    @Test func theEndFromThePlayerCountsAsWatchedWithoutADuration() async {
        let repository = FakeMessagesRepository(messages: [message("m_1", duration: nil)])
        let (model, history) = open(message("m_1", duration: nil), repository: repository)
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(100))
        await model.handle(.ended)
        #expect(await history.finishedIds() == ["m_1"])
    }

    @Test func signingInWithAMessageOpenKeepsSaving() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(store: store)
        await model.load()
        await model.handle(.playing)
        session.isSignedIn = true
        await model.handle(.time(100))
        #expect(await history.resumePoint(for: "m_1") == 100, "Entrar no es que terminó una sesión")
        #expect(await store.saved?.owner == "cuenta-1")
    }

    @Test func aMissingMessageWithoutSummaryShowsNoSpinner() async {
        let (model, _) = open(nil, repository: FakeMessagesRepository(messages: []))
        #expect(model.showsPlayerPlaceholder)
        await model.load()
        #expect(model.unavailable == "Este mensaje ya no está disponible.", "`not_found`: ya no está, no un error")
        #expect(!model.showsPlayerPlaceholder)
    }

    @Test func liveNeverWritesProgress() async {
        let store = MemoryWatchProgressStore()
        let history = WatchHistory(store: store, session: session, now: { Sample.now })
        let model = MessageViewModel(liveVideoId: "live_1", title: "Reunión", history: history)
        await model.handle(.playing)
        await model.handle(.time(600))
        await model.handle(.paused)
        await model.disappear()
        #expect(await store.saves == 0)
        #expect(await history.all().isEmpty)
    }

    @Test func linksWithParentheses() {
        let parts = TextPart.parts(of: "Ver https://es.wikipedia.org/wiki/Fe_(virtud) (o el sitio https://somosamistad.org).")
        #expect(parts == [
            .text("Ver "),
            .link("https://es.wikipedia.org/wiki/Fe_(virtud)", URL(string: "https://es.wikipedia.org/wiki/Fe_(virtud)")!),
            .text(" (o el sitio "),
            .link("https://somosamistad.org", URL(string: "https://somosamistad.org")!),
            .text(")."),
        ])
    }
}

@MainActor
@Suite("Mensajes: la repisa y las series, cada guarda")
struct ContinueAndSeriesGuardTests {
    private let session = FixedSession(isSignedIn: false)

    private func progress(_ id: String, _ seconds: Double = 100, finished: Bool = false, at offset: TimeInterval = 0, duration: Double? = 2520) -> WatchProgress {
        WatchProgress(messageId: id, seconds: seconds, duration: duration, watchedAt: Sample.now.addingTimeInterval(offset), finished: finished)
    }

    @Test func theShelfShowsTenAsksOnlyWhenSomethingChangedAndEmptiesOnClear() async {
        let messages = (0 ..< 12).map { message("m_\($0)") }
        let repository = FakeMessagesRepository(messages: messages)
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: (0 ..< 12).map { progress("m_\($0)", at: Double(-$0)) }), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: repository, history: history)

        await model.loadIfChanged()
        #expect(model.rows.count == 10)
        #expect(await repository.messageRequests.count == 10)

        await model.loadIfChanged()
        #expect(await repository.messageRequests.count == 10, "Nada cambió: no se vuelve a pedir")

        await history.record(messageId: "m_11", seconds: 200, duration: 2520, generation: history.generation)
        await model.loadIfChanged()
        #expect(model.rows.first?.id == "m_11")

        await model.clear()
        #expect(model.rows.isEmpty)
    }

    @Test func anOldShelfLoadDoesNotCoverTheNewOne() async {
        let held = Held(fallback: [])
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_1")]), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: held, history: history)
        let first = Task { await model.load() }
        await held.details.requested()
        await history.clear()
        await model.load()
        await held.details.answer(MessageDetail(summary: message("m_1"), description: nil, views: nil))
        await first.value
        #expect(model.rows.isEmpty, "Lo de antes de borrar no vuelve")
    }

    @Test func clearingDropsAShelfLoadOnTheWay() async {
        let held = Held(fallback: [])
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_1")]), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: held, history: history)
        let first = Task { await model.load() }
        await held.details.requested()
        await model.clear()
        await held.details.answer(MessageDetail(summary: message("m_1"), description: nil, views: nil))
        await first.value
        #expect(model.rows.isEmpty, "«Borrar lo que vi» no lo trae de vuelta")
    }

    @Test func aCancelledShelfLoadKeepsWhatWasShownAndAsksAgain() async {
        let repository = Slow([message("m_1"), message("m_2")], slow: [.detail])
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_1")]), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: repository, history: history)

        // Se cancela antes de que llegue nada (otra pestaña, la lista se deslizó): al aparecer se pide de nuevo.
        let first = Task { await model.loadIfChanged() }
        await eventually("se pide el video") { await repository.count(.detail) == 1 }
        first.cancel()
        await first.value
        await repository.setSlow([])
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_1"])

        // Con filas a la vista, se vio algo más y la recarga se cancela: lo que se veía se queda, tal cual.
        await history.record(messageId: "m_1", seconds: 1260, duration: 2520, generation: history.generation)
        await history.record(messageId: "m_2", seconds: 200, duration: 2520, generation: history.generation)
        await repository.setSlow([.detail])
        let reload = Task { await model.loadIfChanged() }
        await eventually("se pide de nuevo") { await repository.count(.detail) >= 3 }
        reload.cancel()
        await reload.value
        #expect(model.rows.map(\.id) == ["m_1"])
        #expect(model.rows.first?.fraction == 100 / 2520.0, "Una carga cancelada no toca lo que se ve")

        await repository.setSlow([])
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_2", "m_1"])
    }

    @Test func withoutNetworkTheShelfKeepsWhatItKnewAndAsksAgain() async {
        let repository = FakeMessagesRepository(messages: [message("m_1"), message("m_2")])
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_1")]), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: repository, history: history)

        // Arranca sin red: nada que mostrar, y al aparecer se pide de nuevo.
        await repository.setFailure(AppError(.offline))
        await model.loadIfChanged()
        #expect(model.rows.isEmpty)
        await repository.setFailure(nil)
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_1"])

        // Se vio otro y se recarga sin red: lo que ya se sabía se queda; lo nuevo llega cuando vuelve la red.
        await history.record(messageId: "m_2", seconds: 200, duration: 2520, generation: history.generation)
        await repository.setFailure(AppError(.offline))
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_1"])
        #expect(model.rows.first?.fraction == 100 / 2520.0)
        await repository.setFailure(nil)
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_2", "m_1"])
    }

    @Test func whatChangedDuringAShelfLoadIsAskedAgain() async {
        let repository = FirstHeld([message("m_1"), message("m_2")])
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_1")]), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: repository, history: history)
        let first = Task { await model.loadIfChanged() }
        await repository.gate.requested()
        await history.record(messageId: "m_2", seconds: 200, duration: 2520, generation: history.generation)
        await repository.gate.answer(MessageDetail(summary: message("m_1"), description: nil, views: nil))
        await first.value
        #expect(model.rows.map(\.id) == ["m_1"])

        // Se anotó la versión de cuando empezó: lo que cambió mientras tanto se pide.
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_2", "m_1"])
    }

    @Test func aMessageThatIsGoneLeavesEvenIfItWasShown() async {
        let repository = FakeMessagesRepository(messages: [message("m_1"), message("m_2")])
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_1"), progress("m_2", at: -10)]), session: session, now: { Sample.now })
        let model = ContinueWatchingViewModel(repository: repository, history: history)
        await model.loadIfChanged()
        #expect(model.rows.map(\.id) == ["m_1", "m_2"])

        await repository.remove("m_2")
        await model.load()
        #expect(model.rows.map(\.id) == ["m_1"], "Ya no existe: no se deja aunque ya se viera")
    }

    @Test func theSeriesIsAskedUntilItArrivesThenOnlyMarked() async {
        let episodes = [message("m_1"), message("m_2")]
        let repository = FakeMessagesRepository(messages: episodes, series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)])
        let history = WatchHistory(store: MemoryWatchProgressStore(), session: session, now: { Sample.now })
        let model = SeriesViewModel(id: "se_1", repository: repository, history: history)
        await repository.setFailure(AppError(.offline))
        await model.loadIfChanged()
        #expect(model.state.error?.reason == .offline)
        await repository.setFailure(nil)
        await model.loadIfChanged()
        #expect(model.episodes.count == 2)

        await history.record(messageId: "m_1", seconds: 2500, duration: 2520, generation: history.generation)
        await model.loadIfChanged()
        #expect(model.episodes.first?.watched == true)
        #expect(await repository.seriesRequests.count == 2, "Ya llegó: solo se vuelve a marcar")
    }

    @Test func aCancelledSeriesIsNotAnError() async {
        let repository = Slow([], series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: [message("m_1")])], slow: [.series])
        let model = SeriesViewModel(id: "se_1", repository: repository, history: WatchHistory(store: MemoryWatchProgressStore(), session: session))
        let first = Task { await model.loadIfChanged() }
        await eventually("se pide la serie") { await repository.count(.series) == 1 }
        first.cancel()
        await first.value
        #expect(model.state == .loading)
        await repository.setSlow([])
        await model.loadIfChanged()
        #expect(model.title == "Serie")
    }

    @Test func theSeriesListIsNotReloadedOnReturnAndCancellingIsNotAFailure() async {
        let all = (1 ... 3).map { Series(id: "se_\($0)", title: "Serie", coverUrl: nil, episodes: []) }
        let repository = Slow([], series: all, slow: [.seriesList])
        let model = SeriesListViewModel(repository: repository)

        // La primera carga se cancela (se dejó la pantalla): no es un error, y al volver se pide.
        let first = Task { await model.loadIfNeeded() }
        await eventually("se piden las series") { await repository.count(.seriesList) == 1 }
        first.cancel()
        await first.value
        #expect(model.state == .loading)
        await repository.setSlow([.seriesNextPage])
        await model.loadIfNeeded()
        #expect(model.state.value?.items.count == 2)

        // Ya llegó: al volver no se pide de nuevo.
        await model.loadIfNeeded()
        #expect(await repository.count(.seriesList) == 2)

        // Salir con el indicador de la página que sigue a la vista no es que falló.
        let more = Task { await model.loadMore() }
        await eventually("se pide la página que sigue") { await repository.count(.seriesNextPage) == 1 }
        more.cancel()
        await more.value
        #expect(!model.loadMoreFailed)
    }

    @Test func anOldSeriesListArrivingAfterTheNewOneWasCancelledAsksAgain() async {
        let all = (1 ... 3).map { Series(id: "se_\($0)", title: "Serie", coverUrl: nil, episodes: []) }
        let repository = HeldSeriesList(all)
        let model = SeriesListViewModel(repository: repository)
        let first = Task { await model.loadIfNeeded() }
        await repository.first.requested()
        let refreshing = Task { await model.load() }
        await eventually("se pide el refresco") { await repository.firstPages == 2 }
        refreshing.cancel()
        await refreshing.value

        await repository.first.answer(Page(slicing: repository.summaries, first: 2, after: nil))
        await first.value
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2"], "No se queda cargando")
        #expect(await repository.firstPages == 3)
    }

    @Test func refreshingTheSeriesListKeepsWhatWasThere() async {
        let all = (1 ... 3).map { Series(id: "se_\($0)", title: "Serie", coverUrl: nil, episodes: []) }
        let repository = Slow([], series: all)
        let model = SeriesListViewModel(repository: repository)
        await model.loadIfNeeded()
        await repository.setSlow([.seriesList])
        let refresh = Task { await model.load() }
        await eventually("se refresca") { await repository.count(.seriesList) == 2 }
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2"], "Mientras llega lo nuevo, se queda lo que había")
        refresh.cancel()
        await refresh.value
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2"])
    }

    @Test func theSeriesListsNextPageIsTiedToItsLoad() async {
        let all = (1 ... 3).map { Series(id: "se_\($0)", title: "Serie", coverUrl: nil, episodes: []) }
        let repository = Slow([], series: all, slow: [.seriesNextPage])
        let model = SeriesListViewModel(repository: repository)
        await model.loadIfNeeded()
        let old = Task { await model.loadMore() }
        await eventually("se pide la página que sigue") { await repository.count(.seriesNextPage) == 1 }

        // Se refresca a media página: la página de la lista nueva se pide aunque la vieja siga en camino.
        await repository.setSlow([])
        await model.load()
        await model.loadMore()
        #expect(await repository.count(.seriesNextPage) == 2)
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2", "se_3"])

        // La vieja termina (se canceló): no se agrega ni dice que falló.
        old.cancel()
        await old.value
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2", "se_3"])
        #expect(!model.loadMoreFailed)
    }

    @Test func zeroDurationSaysNothingLeft() {
        let row = ContinueRow(message: message("m_1", duration: 0), progress: progress("m_1", duration: 0))
        #expect(row.remaining == nil)
        #expect(row.fraction == 0)
    }

    @Test func theNextAfterTheLastWatchedAndAFailedOrEmptySeries() async {
        let episodes = [message("m_1"), message("m_2"), message("m_3")]
        let series = Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)
        let history = WatchHistory(store: MemoryWatchProgressStore(entries: [progress("m_2", finished: true)]), session: session, now: { Sample.now })
        let model = SeriesViewModel(id: "se_1", repository: FakeMessagesRepository(messages: episodes, series: [series]), history: history)
        await model.loadIfChanged()
        #expect(model.nextEpisode?.id == "m_3", "El primero sin ver después del último visto")

        let failing = SeriesViewModel(id: "se_404", repository: FakeMessagesRepository(series: []), history: history)
        await failing.loadIfChanged()
        #expect(failing.state.error?.code == "not_found")

        let empty = SeriesViewModel(id: "se_0", repository: FakeMessagesRepository(series: [Series(id: "se_0", title: "Nueva", coverUrl: nil, episodes: [])]), history: history)
        await empty.loadIfChanged()
        #expect(empty.emptyText == "Esta serie todavía no tiene episodios.")
        #expect(model.emptyText == nil)
    }

    @Test func seriesListPageThatFailsSaysSo() async {
        let all = (1 ... 3).map { Series(id: "se_\($0)", title: "Serie", coverUrl: nil, episodes: []) }
        let repository = FakeMessagesRepository(series: all, pageSize: 2)
        let model = SeriesListViewModel(repository: repository)
        await model.loadIfNeeded()
        await repository.setFailure(AppError(.offline))
        await model.loadMore()
        #expect(model.loadMoreFailed)
        await model.loadIfNeeded()
        #expect(model.state.value?.items.count == 2, "Al volver no se pierde lo que había")
    }
}
