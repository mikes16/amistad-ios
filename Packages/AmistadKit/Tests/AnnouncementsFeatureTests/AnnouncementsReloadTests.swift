import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AnnouncementsFeature

/// El buzón contesta cuando la prueba lo suelta; lo demás contesta de inmediato.
private struct GatedAnnouncementsRepository: AnnouncementsRepository {
    let gate = Gate<AnnouncementInbox>()

    func inbox(after cursor: String?) async throws -> AnnouncementInbox {
        try await gate.wait()
    }

    func announcement(id: Announcement.ID) async throws -> Announcement {
        Announcement.samples[0]
    }

    func markRead(upTo id: Announcement.ID?) async throws {}

    func markOpened(id: Announcement.ID) async throws {}
}

@MainActor
@Suite("Avisos: refrescar")
struct AnnouncementsReloadTests {
    @Test func theIndicatorShowsOnlyWithoutData() async {
        let repository = GatedAnnouncementsRepository()
        let model = AnnouncementsViewModel(repository: repository, session: FixedSession(isSignedIn: true), now: { Sample.now })

        var load = Task { await model.load() }
        await repository.gate.requested()
        await repository.gate.answer(AnnouncementInbox(nodes: [], pageInfo: .last, unreadCount: 0))
        await load.value
        #expect(model.state == .empty)

        // Vacío: mientras se refresca se ve el indicador, no el buzón vacío.
        load = Task { await model.load() }
        await repository.gate.requested()
        #expect(model.state == .loading)
        await repository.gate.fail(AppError(.offline))
        await load.value
        #expect(model.state == .failed(AppError(.offline)))

        // Con error, igual.
        load = Task { await model.load() }
        await repository.gate.requested()
        #expect(model.state == .loading)
        await repository.gate.answer(AnnouncementInbox.sample)
        await load.value

        // Con datos, se quedan mientras llega lo nuevo (y si falla).
        load = Task { await model.load() }
        await repository.gate.requested()
        #expect(model.state.value?.items == Announcement.samples)
        await repository.gate.fail(AppError(.offline))
        await load.value
        #expect(model.state.value?.items == Announcement.samples)
    }
}
