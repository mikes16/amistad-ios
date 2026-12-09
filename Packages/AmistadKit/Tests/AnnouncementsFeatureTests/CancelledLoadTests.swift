import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AnnouncementsFeature

/// El buzón falso con dos compuertas: la primera página y las que siguen.
private struct PagedHeldAnnouncements: AnnouncementsRepository {
    let fake = FakeAnnouncementsRepository(pageSize: 1)
    let first = Gate<Void>()
    let more = Gate<Void>()

    func inbox(after cursor: String?) async throws -> AnnouncementInbox {
        try await (cursor == nil ? first : more).wait()
        return try await fake.inbox(after: cursor)
    }

    func announcement(id: Announcement.ID) async throws -> Announcement { try await fake.announcement(id: id) }
    func markRead(upTo id: Announcement.ID?) async throws { try await fake.markRead(upTo: id) }
    func markOpened(id: Announcement.ID) async throws { try await fake.markOpened(id: id) }
}

@MainActor
@Suite("Avisos: cargas canceladas y lo leído")
struct AnnouncementsCancelledLoadTests {
    @Test func aCancelledInboxIsNotAnErrorNorMarksRead() async {
        let repository = FakeAnnouncementsRepository()
        let model = AnnouncementsViewModel(repository: repository, session: FixedSession(isSignedIn: true), now: { Sample.now })
        await repository.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.state == .loading, "No dice «No hay conexión»")
        #expect(await repository.markedRead.isEmpty)

        await repository.setFailure(nil)
        await model.load()
        #expect(model.state.value?.items == Announcement.samples)
    }

    @Test func aRefreshThatFailsDoesNotMarkReadAgain() async {
        let repository = FakeAnnouncementsRepository()
        let model = AnnouncementsViewModel(repository: repository, session: FixedSession(isSignedIn: true), now: { Sample.now })
        await model.load()
        #expect(await repository.markedRead == [nil])
        // Jalar para refrescar sin red: el buzón de antes se queda, pero lo nuevo no se leyó.
        await repository.setFailure(AppError(.offline))
        await model.load()
        #expect(model.state.value != nil)
        #expect(await repository.markedRead == [nil], "No se marca leído lo que no llegó")
    }

    @Test func aNextPageOfTheOtherAccountIsNotAdded() async {
        let repository = PagedHeldAnnouncements()
        let session = FixedSession(isSignedIn: true)
        let model = AnnouncementsViewModel(repository: repository, session: session, now: { Sample.now })
        let loading = Task { await model.load() }
        await repository.first.requested()
        await repository.first.answer(())
        await loading.value
        #expect(model.state.value?.items.map(\.id) == ["an_1"])

        // La página que sigue va en camino cuando entra otra cuenta, que pide su buzón.
        let more = Task { await model.loadMore() }
        await repository.more.requested()
        session.switchAccount()
        let reloading = Task { await model.load() }
        await repository.first.requested()
        await repository.first.answer(())
        await reloading.value
        await repository.more.answer(())
        await more.value
        #expect(model.state.value?.items.map(\.id) == ["an_1"], "La página de la otra cuenta no se agrega")
    }

    @Test func aCancelledAnnouncementIsNotAnError() async {
        let repository = FakeAnnouncementsRepository()
        let model = AnnouncementDetailViewModel(id: "an_1", repository: repository, session: FixedSession(isSignedIn: true))
        await repository.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.state == .loading)
        #expect(await repository.markedOpened.isEmpty)
    }

    @Test func cancelledPreferencesSayNothing() async throws {
        let repository = FakeNotificationPreferencesRepository()
        let model = NotificationSettingsViewModel(
            repository: repository, session: FixedSession(isSignedIn: true), permissions: FixedNotificationPermissions(.authorized)
        )
        await repository.setLoadFailure(URLError(.cancelled))
        await model.refresh()
        #expect(model.state == .loading)
        await repository.setLoadFailure(nil)
        await model.refresh()
        _ = try #require(model.state.value)
        // Con las preferencias en pantalla, un refresco cancelado no avisa «No hay conexión».
        await repository.setLoadFailure(URLError(.cancelled))
        await model.refresh()
        #expect(model.problem == nil)
        #expect(model.errorMessage == nil)
    }
}
