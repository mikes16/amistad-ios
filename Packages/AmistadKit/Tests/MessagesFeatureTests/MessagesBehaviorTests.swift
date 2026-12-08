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
        #expect(MessagesViewModel.isCancellation(CancellationError()))
        #expect(MessagesViewModel.isCancellation(URLError(.cancelled)), "Lo que lanza `URLSession` al cancelar")
        #expect(!MessagesViewModel.isCancellation(URLError(.notConnectedToInternet)))
        #expect(!MessagesViewModel.isCancellation(AppError(.offline)))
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

    @Test func thePlayerStartsWithWhatTheListBroughtAndComingBackAsksNothing() async {
        let held = Held(fallback: [])
        let (model, _) = open(repository: held)
        let loading = Task { await model.loadIfNeeded() }
        await held.details.requested()
        #expect(model.playback?.videoId == "yt_m_1", "Sin esperar al mensaje completo")
        await held.details.answer(MessageDetail(summary: message("m_1"), description: nil, views: nil))
        await loading.value

        await model.loadIfNeeded()
        #expect(model.playback?.key == 0, "No se rearma")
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

    @Test func leavingOrGoingToTheBackgroundPausesAndSaves() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(store: store)
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(95))

        await model.visibilityChanged(false)
        #expect(model.playback?.paused == true, "Se pide la pausa al reproductor")
        #expect(await history.resumePoint(for: "m_1") == 95)
        await model.visibilityChanged(true)
        #expect(model.playback?.paused == false)
        #expect(model.playback?.key == 0, "El mismo reproductor, en pausa: no vuelve a empezar")

        await model.foregroundChanged(false)
        #expect(model.playback?.paused == true)
        await model.foregroundChanged(true)
        #expect(model.playback?.paused == false)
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
    }

    @Test func aMissingMessageWithoutSummaryShowsNoSpinner() async {
        let (model, _) = open(nil, repository: FakeMessagesRepository(messages: []))
        #expect(model.showsPlayerPlaceholder)
        await model.load()
        #expect(model.state.error != nil)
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
