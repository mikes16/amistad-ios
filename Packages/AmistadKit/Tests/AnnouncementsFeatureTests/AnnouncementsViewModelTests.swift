import AmistadCore
import Foundation
import Testing
@testable import AnnouncementsFeature

@MainActor
@Suite("Avisos: buzón")
struct AnnouncementsViewModelTests {
    private func makeModel(_ repository: FakeAnnouncementsRepository, signedIn: Bool = true) -> AnnouncementsViewModel {
        AnnouncementsViewModel(repository: repository, session: FixedSession(isSignedIn: signedIn), now: { Sample.now })
    }

    @Test func loadsGroupsAndMarksRead() async {
        let repository = FakeAnnouncementsRepository()
        let model = makeModel(repository)
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state.value?.items == Announcement.samples)
        #expect(model.unreadCount == 1)
        #expect(model.sections.map(\.title) == ["Hoy · 1 sin leer", "Esta semana", "Antes"])
        #expect(model.sections.map { $0.rows.map(\.id) } == [["an_1"], ["an_2"], ["an_3"]])
        #expect(model.sections[0].rows[0].isUnread)
        #expect(model.sections[0].rows[0].overline.hasPrefix("Toda la iglesia · "))
        #expect(await repository.markedRead == [nil])
    }

    @Test func filtersByArea() async {
        let model = makeModel(FakeAnnouncementsRepository())
        await model.load()

        #expect(model.categories == ["Toda la iglesia", "Jóvenes"])
        #expect(model.showsFilters)

        model.selectedCategory = "Jóvenes"
        #expect(model.sections.map(\.title) == ["Esta semana"])
        #expect(model.sections[0].rows.map(\.id) == ["an_2"])
    }

    @Test func withoutSessionDoesNotMarkRead() async {
        let repository = FakeAnnouncementsRepository()
        let model = makeModel(repository, signedIn: false)
        await model.load()
        #expect(model.state.value != nil)
        #expect(await repository.markedRead.isEmpty)
    }

    @Test func emptyInbox() async {
        let repository = FakeAnnouncementsRepository(announcements: [], unreadCount: 0)
        let model = makeModel(repository)
        await model.load()
        #expect(model.state == .empty)
        #expect(model.sections.isEmpty)
        #expect(!model.showsFilters)
        #expect(await repository.markedRead.isEmpty, "Un buzón vacío no se marca como leído")
    }

    @Test func failureShowsTheError() async {
        let repository = FakeAnnouncementsRepository(failing: true)
        let model = makeModel(repository)
        await model.load()
        #expect(model.state == .failed(AppError(.offline)))
        #expect(await repository.markedRead.isEmpty)
    }

    @Test func pagesUntilTheEnd() async {
        let repository = FakeAnnouncementsRepository(pageSize: 2)
        let model = makeModel(repository)
        await model.load()
        #expect(model.state.value?.items.count == 2)
        #expect(model.hasMore)

        await model.loadMore()
        #expect(model.state.value?.items.map(\.id) == ["an_1", "an_2", "an_3"])
        #expect(!model.hasMore)

        await model.loadMore()
        #expect(await repository.requestedCursors == [nil, "2"])
    }
}

@MainActor
@Suite("Avisos: detalle")
struct AnnouncementDetailViewModelTests {
    @Test func fromTheInboxDoesNotAskAgain() async {
        let repository = FakeAnnouncementsRepository()
        let announcement = Announcement.samples[1]
        let model = AnnouncementDetailViewModel(
            id: announcement.id,
            announcement: announcement,
            repository: repository,
            session: FixedSession(isSignedIn: true)
        )
        #expect(model.state.value?.title == "Inscripciones abiertas")

        await model.load()

        #expect(model.state.value?.audience == "Jóvenes")
        #expect(model.state.value?.sent.contains(" · ") == true)
        #expect(await repository.markedOpened == ["an_2"])
    }

    @Test func fromANotificationLoadsById() async {
        let repository = FakeAnnouncementsRepository()
        let model = AnnouncementDetailViewModel(id: "an_3", repository: repository, session: FixedSession(isSignedIn: false))
        #expect(model.state == .loading)

        await model.load()

        #expect(model.state.value?.title == "Gracias por servir")
        #expect(model.state.value?.audience == "Toda la iglesia")
        #expect(await repository.markedOpened.isEmpty, "Sin sesión no se cuenta como abierto")
    }

    @Test func failureShowsTheError() async {
        let repository = FakeAnnouncementsRepository(failing: true)
        let model = AnnouncementDetailViewModel(id: "an_1", repository: repository, session: FixedSession(isSignedIn: true))
        await model.load()
        #expect(model.state == .failed(AppError(.offline)))
        #expect(await repository.markedOpened.isEmpty)
    }
}

@MainActor
@Suite("Avisos: notificaciones")
struct NotificationSettingsViewModelTests {
    private func makeModel(
        _ repository: FakeNotificationPreferencesRepository = FakeNotificationPreferencesRepository(),
        signedIn: Bool = true,
        permissions: FixedNotificationPermissions = FixedNotificationPermissions(.authorized)
    ) -> NotificationSettingsViewModel {
        NotificationSettingsViewModel(repository: repository, session: FixedSession(isSignedIn: signedIn), permissions: permissions)
    }

    @Test func loadsPreferencesWithSession() async throws {
        let model = makeModel()
        #expect(model.state == .loading)

        await model.refresh()

        let choices = try #require(model.state.value)
        #expect(choices.eventReminders)
        #expect(choices.categories.map(\.name) == ["Niños", "Jóvenes"])
        #expect(choices.categories.map(\.isOn) == [true, false])
        #expect(model.errorMessage == nil)
    }

    @Test func withoutSessionOnlyReadsThePermission() async {
        let model = makeModel(signedIn: false, permissions: FixedNotificationPermissions(.notDetermined))
        await model.refresh()
        #expect(model.state == .loading)
        #expect(model.permission == .notDetermined)
        #expect(model.permissionAction == .enable)

        await model.requestPermission()
        #expect(model.permission == .authorized)
        #expect(model.permissionAction == nil)
    }

    @Test func aPermissionTheAppDoesNotKnowOffersNothing() async {
        let denied = makeModel(permissions: FixedNotificationPermissions(.denied))
        await denied.refresh()
        #expect(denied.permissionAction == .openSettings)

        // Ni «Abrir Ajustes» ni el texto de notificaciones apagadas.
        let unknown = makeModel(permissions: FixedNotificationPermissions(.unknown))
        await unknown.refresh()
        #expect(unknown.permissionAction == nil)
    }

    @Test func togglesAreSaved() async {
        let repository = FakeNotificationPreferencesRepository()
        let model = makeModel(repository)
        await model.refresh()

        await model.setCategory("c_2", enabled: true)
        await model.setEventReminders(false)

        #expect(model.state.value?.categories.map(\.isOn) == [true, true])
        #expect(model.state.value?.eventReminders == false)
        let updates = await repository.updates
        #expect(updates.count == 2)
        #expect(updates[0].categories == ["c_2": true])
        #expect(updates[1].eventReminders == false)
    }

    @Test func aFailedSaveGoesBackAndWarns() async {
        let model = makeModel(FakeNotificationPreferencesRepository(failsToSave: true))
        await model.refresh()

        await model.setCategory("c_1", enabled: false)
        await model.setEventReminders(false)

        #expect(model.state.value?.categories.map(\.isOn) == [true, false])
        #expect(model.state.value?.eventReminders == true)
        #expect(model.errorMessage == AppError(.offline).message)
    }

    @Test func failureToLoadShowsTheError() async {
        let model = makeModel(FakeNotificationPreferencesRepository(failsToLoad: true))
        await model.refresh()
        #expect(model.state == .failed(AppError(.offline)))
        #expect(model.errorMessage == AppError(.offline).message)
    }
}
