import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import EventsFeature

/// Contesta cuando la prueba lo suelta.
private struct GatedEventsRepository: EventsRepository {
    let gate = Gate<Page<EventCard>>()

    func events(after cursor: String?, from day: CalendarDay) async throws -> Page<EventCard> {
        try await gate.wait()
    }

    func event(id: EventCard.ID) async throws -> Event {
        throw AppError(.failed, code: "not_found")
    }
}

@MainActor
@Suite("Eventos: refrescar")
struct EventsReloadTests {
    @Test func theIndicatorShowsOnlyWithoutData() async {
        let repository = GatedEventsRepository()
        let model = EventsViewModel(repository: repository, now: { Sample.now })

        var load = Task { await model.load() }
        await repository.gate.requested()
        await repository.gate.answer(Page(nodes: [], pageInfo: .last))
        await load.value
        #expect(model.state == .empty)

        // Vacía: mientras se refresca se ve el indicador, no «No hay eventos próximos».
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
        await repository.gate.answer(Page(nodes: EventCard.samples, pageInfo: .last))
        await load.value

        // Con datos, se quedan mientras llega lo nuevo (y si falla).
        load = Task { await model.load() }
        await repository.gate.requested()
        #expect(model.state.value?.items == EventCard.samples)
        await repository.gate.fail(AppError(.offline))
        await load.value
        #expect(model.state.value?.items == EventCard.samples)
    }
}
