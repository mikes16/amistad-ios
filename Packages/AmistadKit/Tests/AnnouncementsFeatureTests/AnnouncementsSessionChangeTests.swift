import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AnnouncementsFeature

/// El buzón falso, pero cada respuesta espera a que la prueba la suelte.
private struct HeldAnnouncements: AnnouncementsRepository {
    let fake = FakeAnnouncementsRepository()
    let held = Gate<Void>()

    func inbox(after cursor: String?) async throws -> AnnouncementInbox {
        try await held.wait()
        return try await fake.inbox(after: cursor)
    }

    func announcement(id: Announcement.ID) async throws -> Announcement {
        try await held.wait()
        return try await fake.announcement(id: id)
    }

    func markRead(upTo id: Announcement.ID?) async throws {
        try await fake.markRead(upTo: id)
    }

    func markOpened(id: Announcement.ID) async throws {
        try await fake.markOpened(id: id)
    }
}

/// Mis preferencias falsas, pero cada respuesta espera a que la prueba la suelte.
private struct HeldPreferences: NotificationPreferencesRepository {
    let fake = FakeNotificationPreferencesRepository()
    let held = Gate<Void>()

    func preferences() async throws -> NotificationPreferences {
        try await held.wait()
        return try await fake.preferences()
    }

    func update(eventReminders: Bool?, categories: [String: Bool]) async throws -> NotificationPreferences {
        try await held.wait()
        return try await fake.update(eventReminders: eventReminders, categories: categories)
    }
}

/// D: lo pedido con la sesión A que llega cuando ya es la sesión B se descarta.
@MainActor
@Suite("Avisos: cambiar de sesión con una respuesta en camino")
struct AnnouncementsSessionChangeTests {
    @Test func theInboxOfTheOtherAccountIsDiscarded() async {
        let repository = HeldAnnouncements()
        let session = FixedSession(isSignedIn: true)
        let model = AnnouncementsViewModel(repository: repository, session: session, now: { Sample.now })

        let loading = Task { await model.load() }
        await repository.held.requested()
        session.switchAccount()
        await repository.held.answer(())
        await loading.value

        #expect(model.state == .loading)
        #expect(model.unreadCount == 0)
        // Lo leído de A no se marca con la sesión de B.
        #expect(await repository.fake.markedRead.isEmpty)
    }

    @Test func aLoadedInboxIsNotShownToTheOtherAccount() async {
        let repository = HeldAnnouncements()
        let session = FixedSession(isSignedIn: true)
        let model = AnnouncementsViewModel(repository: repository, session: session, now: { Sample.now })
        let loading = Task { await model.load() }
        await repository.held.requested()
        await repository.held.answer(())
        await loading.value
        #expect(model.state.value != nil)
        #expect(model.unreadCount == 1)

        session.switchAccount()

        #expect(model.state == .loading)
        #expect(model.unreadCount == 0)
    }

    @Test func anAnnouncementOpenedByTheOtherAccountIsNotCounted() async {
        let repository = HeldAnnouncements()
        let session = FixedSession(isSignedIn: true)
        let model = AnnouncementDetailViewModel(id: "an_1", repository: repository, session: session)

        let loading = Task { await model.load() }
        await repository.held.requested()
        session.switchAccount()
        await repository.held.answer(())
        await loading.value

        #expect(await repository.fake.markedOpened.isEmpty)
    }

    @Test func thePreferencesOfTheOtherAccountAreDiscarded() async {
        let repository = HeldPreferences()
        let session = FixedSession(isSignedIn: true)
        let model = NotificationSettingsViewModel(
            repository: repository,
            session: session,
            permissions: FixedNotificationPermissions(.authorized)
        )

        let refreshing = Task { await model.refresh() }
        await repository.held.requested()
        session.switchAccount()
        await repository.held.answer(())
        await refreshing.value

        #expect(model.state == .loading)
        #expect(model.problem == nil)
    }

    @Test func aChangeSavedWithTheOtherAccountIsDiscarded() async throws {
        let repository = HeldPreferences()
        let session = FixedSession(isSignedIn: true)
        let model = NotificationSettingsViewModel(
            repository: repository,
            session: session,
            permissions: FixedNotificationPermissions(.authorized)
        )
        let refreshing = Task { await model.refresh() }
        await repository.held.requested()
        await repository.held.answer(())
        await refreshing.value
        #expect(try #require(model.state.value).eventReminders)

        let saving = Task { await model.setEventReminders(false) }
        await repository.held.requested()
        session.switchAccount()
        await repository.held.answer(())
        await saving.value

        // Las preferencias de A no se muestran con la sesión de B.
        #expect(model.state == .loading)
        #expect(model.problem == nil)
    }
}
