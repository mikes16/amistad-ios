import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import MessagesFeature

/// Contesta cuando la prueba lo suelta.
private struct GatedMessagesRepository: MessagesRepository {
    let gate = Gate<Page<MessageSummary>>()

    func messages(after cursor: String?, kind: MessageKind, search: String?) async throws -> Page<MessageSummary> {
        try await gate.wait()
    }

    func message(id: MessageSummary.ID) async throws -> MessageDetail { throw AppError(.failed) }
    func series(id: Series.ID) async throws -> Series { throw AppError(.failed) }
    func seriesList(after cursor: String?) async throws -> Page<SeriesSummary> { throw AppError(.failed) }
}

@MainActor
@Suite("Mensajes: refrescar")
struct MessagesReloadTests {
    @Test func theIndicatorShowsOnlyWithoutData() async {
        let repository = GatedMessagesRepository()
        let model = MessagesViewModel(repository: repository, now: { Sample.now })

        var load = Task { await model.load() }
        await repository.gate.requested()
        await repository.gate.answer(Page(nodes: [], pageInfo: .last))
        await load.value
        #expect(model.state == .empty)

        // Vacía: mientras se refresca se ve el indicador, no la lista vacía.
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
        await repository.gate.answer(Page(nodes: MessageSummary.samples, pageInfo: .last))
        await load.value

        // Con datos, se quedan mientras llega lo nuevo (y si falla).
        load = Task { await model.load() }
        await repository.gate.requested()
        #expect(model.state.value?.items == MessageSummary.samples)
        await repository.gate.fail(AppError(.offline))
        await load.value
        #expect(model.state.value?.items == MessageSummary.samples)
    }
}
