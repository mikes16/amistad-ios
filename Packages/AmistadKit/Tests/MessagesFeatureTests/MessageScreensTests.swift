import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import MessagesFeature

/// Mensajes de ejemplo con un título y tipo dados.
func message(_ id: String, _ title: String = "Mensaje", kind: MessageKind = .message, duration: Int? = 2520) -> MessageSummary {
    MessageSummary(
        id: id, title: title, kind: kind, thumbnailUrl: nil, durationSeconds: duration, publishedAt: Sample.now,
        url: "https://www.youtube.com/watch?v=\(id)", youtubeVideoId: "yt_\(id)"
    )
}

/// Mensajes cuyas respuestas suelta la prueba.
private struct HeldMessages: MessagesRepository {
    let pages = Gate<Page<MessageSummary>>()
    let details = Gate<MessageDetail>()

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        try await pages.wait()
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail { try await details.wait() }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> { throw AppError(.failed) }
}

@MainActor
@Suite("Mensajes: buscar y filtrar")
struct MessagesSearchTests {
    private let all = [message("m_1", "Fe en lo cotidiano"), message("m_2", "Esperanza"), message("w_1", "Cantos de fe", kind: .worship)]

    @Test func searchingWaitsAndCancelsTheOneBefore() async {
        let repository = FakeMessagesRepository(messages: all)
        let sleeps = Gate<Void>()
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in try await sleeps.wait() })
        await model.load()

        model.searchChanged("f")
        await sleeps.requested()
        model.searchChanged("fe")
        await sleeps.requested(2)
        await sleeps.answer(())
        await sleeps.answer(())
        for _ in 0 ..< 50 { await Task.yield() }

        #expect(await repository.requests.map(\.search) == [nil, "fe"], "La primera se canceló durante la espera")
        #expect(model.rows.map(\.id) == ["m_1"])
    }

    @Test func anOldAnswerDoesNotReplaceTheNewOne() async {
        let held = HeldMessages()
        let model = MessagesViewModel(repository: held, now: { Sample.now }, sleep: { _ in })
        let first = Task { await model.load() }
        await held.pages.requested()
        model.searchChanged("esperanza")
        await held.pages.requested(2)
        await held.pages.answerNewest(Page(nodes: [message("m_2", "Esperanza")], pageInfo: .last))
        for _ in 0 ..< 50 { await Task.yield() }
        await held.pages.answer(Page(nodes: all, pageInfo: .last))
        await first.value

        #expect(model.rows.map(\.id) == ["m_2"])
    }

    @Test func kindAndEmptyTexts() async {
        let repository = FakeMessagesRepository(messages: all)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        await model.load()
        await model.select(.worship)
        #expect(model.rows.map(\.id) == ["w_1"])
        await model.select(.worship)
        #expect(await repository.requests.count == 2, "El mismo tipo no vuelve a pedir")

        #expect(MessagesViewModel(repository: FakeMessagesRepository(messages: []), sleep: { _ in }).emptyText == "Todavía no hay mensajes")
        #expect(model.emptyText == "Todavía no hay alabanza")
        model.searchChanged("  nada  ")
        for _ in 0 ..< 50 { await Task.yield() }
        #expect(model.emptyText == "No encontramos nada con «nada».")
        #expect(await repository.requests.last?.search == "nada")
    }

    @Test func pagesWithTheSameSearch() async {
        let many = (1 ... 5).map { message("m_\($0)", "Fe \($0)") }
        let repository = FakeMessagesRepository(messages: many, pageSize: 2)
        let model = MessagesViewModel(repository: repository, now: { Sample.now }, sleep: { _ in })
        model.searchChanged("fe")
        for _ in 0 ..< 50 { await Task.yield() }
        await model.loadMore()
        await model.loadMore()
        #expect(model.rows.count == 5)
        #expect(!model.hasMore)
        #expect(await repository.requests.map(\.search) == ["fe", "fe", "fe"])
    }
}

@MainActor
@Suite("Mensajes: un mensaje y su reproductor")
struct MessageViewModelTests {
    private let session = FixedSession(isSignedIn: false)

    private func open(
        _ summary: MessageSummary = message("m_1"),
        series: [Series] = [],
        seriesId: String? = nil,
        store: MemoryWatchProgressStore = MemoryWatchProgressStore(),
        messages: [MessageSummary]? = nil
    ) -> (MessageViewModel, WatchHistory) {
        let history = WatchHistory(store: store, session: session, now: { Sample.now })
        let repository = FakeMessagesRepository(messages: messages ?? [summary], series: series)
        return (MessageViewModel(messageId: summary.id, summary: summary, seriesId: seriesId, repository: repository, history: history, now: { Sample.now }), history)
    }

    @Test func showsTheMessageWithLinksAndShare() async {
        let (model, _) = open()
        await model.load()
        #expect(model.title == "Mensaje")
        #expect(model.detail == "\(Fmt.longDay(Sample.now)) · 1,234 vistas")
        #expect(model.description == [.text("Del domingo. Notas en "), .link("https://somosamistad.org/notas", URL(string: "https://somosamistad.org/notas")!), .text(".")])
        #expect(model.shareURL?.absoluteString == "https://www.youtube.com/watch?v=m_1")
        #expect(model.playback == PlaybackRequest(videoId: "yt_m_1", startSeconds: 0, key: 0))
    }

    @Test func itResumesAndCanStartOver() async {
        let store = MemoryWatchProgressStore(entries: [
            WatchProgress(messageId: "m_1", seconds: 754, duration: 2520, watchedAt: Sample.now, finished: false),
        ])
        let (model, _) = open(store: store)
        await model.load()
        #expect(model.playback?.startSeconds == 754)
        #expect(model.resumeNote == "Retomas en 12:34")

        model.startOver()
        #expect(model.playback == PlaybackRequest(videoId: "yt_m_1", startSeconds: 0, key: 1))
        #expect(model.resumeNote == nil)
    }

    @Test func itSavesEveryFewSecondsWhilePlayingAndOnLeaving() async {
        let store = MemoryWatchProgressStore()
        let (model, history) = open(store: store)
        await model.load()

        await model.handle(.playing)
        await model.handle(.time(31))
        #expect(await store.saves == 1)
        await model.handle(.time(35))
        #expect(await store.saves == 1, "No en cada segundo")
        await model.handle(.time(41))
        #expect(await store.saves == 2)

        await model.handle(.paused)
        await model.handle(.time(44))
        #expect(await store.saves == 3, "En pausa se guarda, y sin reproducir no se vuelve a guardar")
        await model.disappear()
        #expect(await history.resumePoint(for: "m_1") == 44)
    }

    @Test func theEndCountsAsWatchedAndOffersTheNextEpisode() async {
        let episodes = [message("m_1"), message("m_2"), message("m_3")]
        let (model, history) = open(episodes[0], series: [Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)], seriesId: "se_1", messages: episodes)
        await model.load()
        #expect(model.nextEpisodes.map(\.id) == ["m_2", "m_3"])
        #expect(model.nextEpisode == nil, "No antes de terminar")

        await model.handle(.duration(2520))
        await model.handle(.playing)
        await model.handle(.ended)
        #expect(model.nextEpisode?.id == "m_2", "Se ofrece; no se reproduce solo")
        #expect(model.playback?.videoId == "yt_m_1")
        #expect(await history.finishedIds() == ["m_1"])
    }

    @Test func aPlayerErrorOffersYouTube() async {
        let (model, _) = open()
        await model.load()
        await model.handle(.failed)
        #expect(model.playerFailed)
        #expect(model.youtubeURL?.absoluteString == "https://www.youtube.com/watch?v=yt_m_1")
    }

    @Test func aMessageThatNoLongerExistsKeepsWhatItHad() async {
        let (model, _) = open(messages: [])
        await model.load()
        #expect(model.title == "Mensaje", "Se ve lo que ya traía la lista")
        #expect(model.playback != nil)
    }

    @Test func liveOpensTheStream() async {
        let model = MessageViewModel(liveVideoId: "live_1", title: "Reunión del domingo")
        #expect(model.isLive)
        #expect(model.playback == PlaybackRequest(videoId: "live_1", startSeconds: 0, key: 0))
        #expect(model.title == "Reunión del domingo")
        await model.load()
        await model.handle(.playing)
        await model.handle(.time(600))
        await model.disappear()
        #expect(model.youtubeURL?.absoluteString == "https://www.youtube.com/watch?v=live_1")
    }

    @Test func clockTexts() {
        #expect(MessageViewModel.clock(754) == "12:34")
        #expect(MessageViewModel.clock(3723) == "1:02:03")
        #expect(MessageViewModel.grouped(1234567) == "1,234,567")
        #expect(MessageViewModel.grouped(12) == "12")
    }
}

@MainActor
@Suite("Mensajes: series y «Seguir viendo»")
struct SeriesAndContinueTests {
    private let session = FixedSession(isSignedIn: false)
    private let episodes = [message("m_1"), message("m_2"), message("m_3"), message("m_4")]

    private func history(_ entries: [WatchProgress]) -> WatchHistory {
        WatchHistory(store: MemoryWatchProgressStore(entries: entries), session: session, now: { Sample.now })
    }

    private func progress(_ id: String, _ seconds: Double = 100, finished: Bool = false, at offset: TimeInterval = 0) -> WatchProgress {
        WatchProgress(messageId: id, seconds: seconds, duration: 2520, watchedAt: Sample.now.addingTimeInterval(offset), finished: finished)
    }

    @Test func seriesMarksWatchedAndTheNextOne() async {
        let series = Series(id: "se_1", title: "Serie", coverUrl: nil, episodes: episodes)
        let model = SeriesViewModel(id: "se_1", repository: FakeMessagesRepository(messages: episodes, series: [series]), history: history([
            progress("m_1", finished: true), progress("m_2", finished: true),
        ]))
        await model.load()
        #expect(model.episodes.map(\.watched) == [true, true, false, false])
        #expect(model.nextEpisode?.id == "m_3")
        #expect(model.episodes.map(\.isNext) == [false, false, true, false])
        #expect(model.episodes.map(\.number) == [1, 2, 3, 4])

        // Uno a medias va primero.
        let inProgress = SeriesViewModel(id: "se_1", repository: FakeMessagesRepository(messages: episodes, series: [series]), history: history([
            progress("m_1", finished: true), progress("m_4", 300),
        ]))
        await inProgress.load()
        #expect(inProgress.nextEpisode?.id == "m_4")

        // Sin ver nada, el primero; visto todo, ninguno.
        let fresh = SeriesViewModel(id: "se_1", repository: FakeMessagesRepository(messages: episodes, series: [series]), history: history([]))
        await fresh.load()
        #expect(fresh.nextEpisode?.id == "m_1")
        let done = SeriesViewModel(id: "se_1", repository: FakeMessagesRepository(messages: episodes, series: [series]), history: history(
            episodes.map { progress($0.id, finished: true) }
        ))
        await done.load()
        #expect(done.nextEpisode == nil)

        // Visto el último pero no el primero: el que falta.
        let gap = SeriesViewModel(id: "se_1", repository: FakeMessagesRepository(messages: episodes, series: [series]), history: history([
            progress("m_4", finished: true),
        ]))
        await gap.load()
        #expect(gap.nextEpisode?.id == "m_1")
    }

    @Test func seriesListPages() async {
        let series = (1 ... 3).map { Series(id: "se_\($0)", title: "Serie \($0)", coverUrl: nil, episodes: []) }
        let model = SeriesListViewModel(repository: FakeMessagesRepository(series: series, pageSize: 2))
        await model.load()
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2"])
        await model.loadMore()
        #expect(model.state.value?.items.map(\.id) == ["se_1", "se_2", "se_3"])
        #expect(!model.hasMore)
    }

    @Test func continueWatchingWithItsProgressAndWithoutWhatIsGone() async {
        let repository = FakeMessagesRepository(messages: [message("m_1"), message("m_2")])
        let history = history([progress("m_1", 1260, at: 0), progress("m_2", 100, finished: true), progress("m_gone", 200, at: -10)])
        let model = ContinueWatchingViewModel(repository: repository, history: history)

        await model.load()

        #expect(model.rows.map(\.id) == ["m_1"], "Lo terminado no; lo que ya no existe tampoco")
        #expect(model.rows.first?.fraction == 0.5)
        #expect(model.rows.first?.remaining == "Quedan 21 min")
        #expect(await !history.all().contains { $0.messageId == "m_gone" }, "Se quitó sin ruido")

        // Sin red no se quita nada, y lo que ya se veía se queda.
        await repository.setFailure(AppError(.offline))
        await model.load()
        #expect(model.rows.map(\.id) == ["m_1"])
        #expect(await history.continueWatching().map(\.messageId) == ["m_1"])

        await model.clear()
        #expect(await history.all().isEmpty)
    }
}
