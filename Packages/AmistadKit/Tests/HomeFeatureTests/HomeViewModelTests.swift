import AmistadCore
import Foundation
import Testing
@testable import HomeFeature

@MainActor
@Suite("Inicio: view model")
struct HomeViewModelTests {
    private func makeModel(
        _ repository: FakeHomeRepository = FakeHomeRepository(),
        signedIn: Bool = true,
        onConfig: @escaping @MainActor (RemoteConfig) -> Void = { _ in }
    ) -> HomeViewModel {
        HomeViewModel(
            repository: repository,
            session: FixedSession(isSignedIn: signedIn),
            registrationChanges: RegistrationChangeCounter(),
            inviteURL: URL(string: "https://somosamistad.org")!,
            onConfig: onConfig,
            now: { Sample.now }
        )
    }

    @Test func startsLoading() {
        let model = makeModel()
        #expect(model.state == .loading)
        #expect(model.content == nil)
        #expect(model.greeting == "Hola")
    }

    @Test func loadsFeedAndMineWithSession() async {
        let repository = FakeHomeRepository()
        var configs: [RemoteConfig] = []
        let model = makeModel(repository, onConfig: { configs.append($0) })

        await model.load()

        #expect(model.state == .loaded(.sample))
        #expect(model.mine == .sample)
        #expect(model.greeting == "Hola, Ana")
        #expect(model.accountName == "Ana Lucía Torres")
        #expect(model.mine?.registrations.map(\.id) == ["r_1", "r_2"])
        #expect(configs == [.sample])
        #expect(await repository.feedRequests == [CalendarDay(year: 2026, month: 12, day: 12)])
        #expect(await repository.mineRequests == 1)
    }

    @Test func withoutSessionDoesNotAskForMine() async {
        let repository = FakeHomeRepository()
        let model = makeModel(repository, signedIn: false)

        await model.load()

        #expect(model.state.value != nil)
        #expect(model.mine == nil)
        #expect(model.greeting == "Hola")
        #expect(model.accountName == nil)
        #expect(model.content?.nextEvent == nil)
        #expect(await repository.mineRequests == 0)
    }

    @Test func failureShowsTheError() async {
        var configs: [RemoteConfig] = []
        let model = makeModel(FakeHomeRepository(failing: true), onConfig: { configs.append($0) })

        await model.load()

        #expect(model.state == .failed(AppError(.offline)))
        #expect(model.state.error?.message == "No hay conexión. Revisa tu internet e inténtalo de nuevo.")
        #expect(model.content == nil)
        #expect(model.mine == nil)
        #expect(configs.isEmpty)
    }

    @Test func aFailedRefreshKeepsMine() async {
        let repository = FakeHomeRepository()
        let model = makeModel(repository)
        await model.load()
        #expect(model.mine == .sample)

        await repository.setFailure(AppError(.offline))
        await model.load()

        #expect(model.mine == .sample)
        #expect(model.greeting == "Hola, Ana")
        #expect(model.content?.nextEvent != nil)
        #expect(model.state == .loaded(.sample))
        #expect(await repository.mineRequests == 2)
    }

    @Test func signingOutClearsMine() async {
        let repository = FakeHomeRepository()
        let session = FixedSession(isSignedIn: true)
        let model = HomeViewModel(
            repository: repository,
            session: session,
            registrationChanges: RegistrationChangeCounter(),
            inviteURL: URL(string: "https://somosamistad.org")!,
            now: { Sample.now }
        )
        await model.load()
        #expect(model.mine == .sample)

        session.isSignedIn = false
        await model.load()

        #expect(model.mine == nil)
        #expect(model.greeting == "Hola")
    }

    @Test func emptyWeekShowsOnlyWhatAlwaysIsThere() async throws {
        let model = makeModel(FakeHomeRepository(feed: .empty), signedIn: false)

        await model.load()

        let content = try #require(model.content)
        #expect(content.announcement == nil)
        #expect(content.gathering == nil)
        #expect(content.nextEvent == nil)
        #expect(content.messages == nil)
        #expect(content.events.isEmpty)
        #expect(content.groups == nil)
        #expect(content.shortcuts.map(\.label) == RemoteConfig.sample.home.shortcuts.map(\.label.localized))
        #expect(content.shortcuts.map(\.index) == [0, 1])
    }

    @Test func contentFollowsTheHomeRules() async throws {
        let model = makeModel()
        await model.load()
        let content = try #require(model.content)

        // El aviso más reciente sin leer, con cuántos faltan.
        #expect(content.announcement == AnnouncementHighlight(announcement: Announcement.samples[0], unreadCount: 1))
        #expect(content.announcement?.tag == "Aviso")

        // La reunión de mañana: cuenta regresiva, horarios del día y cómo llegar.
        let gathering = try #require(content.gathering)
        #expect(!gathering.isLive)
        #expect(gathering.overline == "Próxima reunión")
        #expect(gathering.countdown == "Falta 1 día")
        #expect(gathering.title == Fmt.weekday(Live.sample.nextGathering!.startsAt))
        #expect(gathering.subtitle == Fmt.times(of: EventCard.samples[0].days[0]))
        #expect(gathering.mapsURL?.absoluteString == "https://maps.example.org/amistad")
        #expect(gathering.watchURL != nil)
        #expect(gathering.liveVideoId == nil, "Fuera del aire no hay video en vivo")

        // Mi próximo evento confirmado.
        let next = try #require(content.nextEvent)
        #expect(next.registration.id == "r_1")
        #expect(next.ticketsButton == "Boletos")
        #expect(next.detail.hasSuffix("2 boletos"))

        // Mensajes: el más reciente en grande, «Nuevo» solo la primera semana, y la serie.
        let messages = try #require(content.messages)
        #expect(messages.latest.id == "m_1")
        #expect(messages.latest.isNew)
        #expect(messages.latest.duration == "42 min")
        #expect(messages.others.map(\.id) == ["m_2"])
        #expect(messages.others[0].isNew == false)
        #expect(messages.series?.subtitle == "6 mensajes")
        #expect(messages.series?.id == SeriesSummary.sample.id, "La serie se ve en la app")
        #expect(messages.latest.message.id == "m_1", "El mensaje se ve en la app")

        // Ni la reunión general ni lo cancelado se anuncian como próximo evento.
        #expect(content.events.map(\.id) == ["ev_2"])

        // Un mosaico por tipo de grupo, con conteo porque llegaron todos.
        #expect(content.groups?.tiles.map(\.title) == ["Grupos pequeños", "Ministerios"])
        #expect(content.groups?.tiles.map(\.count) == ["1 grupo", "1 grupo"])
    }

    @Test func liveGatheringAndOldReadAnnouncement() {
        var old = Announcement.samples[2]
        old = Announcement(
            id: old.id, title: old.title, body: old.body, categoryId: nil, categoryName: nil,
            eventId: nil, link: old.link, read: true, sentAt: old.sentAt
        )
        let feed = HomeFeed(
            live: Live(isLive: true, watchUrl: "https://youtube.com/live", youtubeVideoId: "x", nextGathering: nil),
            announcements: AnnouncementInbox(nodes: [old], pageInfo: .last, unreadCount: 0),
            messages: Page(nodes: [], pageInfo: .last),
            seriesList: Page(nodes: [], pageInfo: .last),
            events: Page(nodes: [], pageInfo: PageInfo(endCursor: "c", hasNextPage: true)),
            groups: Page(nodes: GroupSummary.samples, pageInfo: PageInfo(endCursor: "c", hasNextPage: true)),
            config: .sample
        )
        let content = HomeContent(feed: feed, mine: nil, now: Sample.now, site: URL(string: "https://somosamistad.org")!, isSignedIn: true)

        #expect(content.announcement == nil, "Un aviso leído de hace más de una semana no se destaca")
        #expect(content.gathering?.title == "Estamos en vivo")
        #expect(content.gathering?.overline == "En vivo ahora")
        #expect(content.gathering?.countdown == nil)
        #expect(content.gathering?.subtitle == nil)
        #expect(content.groups?.tiles.map(\.count) == [nil, nil], "Sin todos los grupos no se muestra el conteo")
    }
}

@MainActor
@Suite("Inicio: un apartado como próximo evento")
struct HomeHeldRegistrationTests {
    private func content(_ registrations: [MyRegistration]) async throws -> HomeContent {
        let model = HomeViewModel(
            repository: FakeHomeRepository(mine: HomeMine(me: .sample, registrations: registrations)),
            session: FixedSession(isSignedIn: true),
            registrationChanges: RegistrationChangeCounter(),
            inviteURL: URL(string: "https://somosamistad.org")!,
            now: { Sample.now }
        )
        await model.load()
        return try #require(model.content)
    }

    @Test func aHoldSaysUntilWhenAndOpensMyRegistration() async throws {
        let next = try #require(try await content([MyRegistration.samples[1]]).nextEvent)
        #expect(next.registration.id == "r_2")
        #expect(next.detail == "Apartado · paga antes del miércoles 16 de diciembre, 12:00 a.m.")
        #expect(next.ticketsButton == nil, "Un apartado no tiene boletos")
        #expect(next.opensRegistration)
    }

    @Test func aHoldPastItsDeadlineDoesNotSayPayBefore() async throws {
        let held = MyRegistration.samples[1]
        let late = MyRegistration(
            id: held.id, status: held.status, balanceDue: held.balanceDue, event: held.event, tickets: [],
            payBy: Sample.date("2026-12-12T16:00:00Z")
        )
        let next = try #require(try await content([late]).nextEvent)
        #expect(next.detail == "Apartado · venció el plazo de pago", "La fecha ya pasó aunque la API no lo marque vencido")
        #expect(next.opensRegistration)
    }

    @Test func aCardHoldShowsItsClock() async throws {
        let held = MyRegistration.samples[1]
        let card = MyRegistration(
            id: held.id, status: held.status, balanceDue: held.balanceDue, event: held.event, tickets: [],
            holdExpiresAt: Sample.now.addingTimeInterval(12 * 60)
        )
        let next = try #require(try await content([card]).nextEvent)
        #expect(next.detail == "Termina tu pago · quedan 12 min", "Sin fecha límite: el reloj del apartado, no «falta pagar»")
        #expect(next.detail(at: Sample.now.addingTimeInterval(11 * 60 + 30)) == "Termina tu pago · queda menos de 1 min")
        #expect(next.detail(at: Sample.now.addingTimeInterval(13 * 60)) == "Apartado · venció el plazo para pagar")
        #expect(next.opensRegistration)
        #expect(next.ticketsButton == nil)
    }

    @Test func aConfirmedOneKeepsItsTickets() async throws {
        let next = try #require(try await content(MyRegistration.samples).nextEvent)
        #expect(next.registration.id == "r_1")
        #expect(next.ticketsButton == "Boletos")
        #expect(!next.opensRegistration)
    }

    @Test func aCancelledEventIsNotTheNextOne() async throws {
        let held = MyRegistration.samples[1]
        let cancelled = MyRegistration(
            id: held.id, status: held.status, balanceDue: held.balanceDue,
            event: RegisteredEvent(id: held.event.id, title: held.event.title, startsOn: held.event.startsOn,
                                   endsOn: held.event.endsOn, cancelled: true),
            tickets: [], payBy: held.payBy
        )
        #expect(try await content([cancelled]).nextEvent == nil)
    }
}

@Suite("Inicio: en vivo")
struct HomeLiveTests {
    private func card(_ live: Live) -> GatheringCard? {
        GatheringCard(live: live, event: nil, now: Sample.now)
    }

    @Test func withTheVideoItOpensInTheAppWithoutItTheAddress() {
        let withVideo = card(Live(isLive: true, watchUrl: "https://youtube.com/live/x", youtubeVideoId: "vid_1", nextGathering: nil))
        #expect(withVideo?.liveVideoId == "vid_1")

        let withoutVideo = card(Live(isLive: true, watchUrl: "https://youtube.com/live/x", youtubeVideoId: nil, nextGathering: nil))
        #expect(withoutVideo?.liveVideoId == nil)
        #expect(withoutVideo?.watchURL?.absoluteString == "https://youtube.com/live/x", "Sin id, la dirección fuera de la app")

        let empty = card(Live(isLive: true, watchUrl: nil, youtubeVideoId: "", nextGathering: nil))
        #expect(empty?.liveVideoId == nil)

        // Fuera del aire, aunque haya un id, no se abre ningún video en vivo.
        let offAir = card(Live(isLive: false, watchUrl: nil, youtubeVideoId: "vid_viejo", nextGathering: Live.sample.nextGathering))
        #expect(offAir?.liveVideoId == nil)
    }
}
