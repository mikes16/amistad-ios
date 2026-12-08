import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import GroupsFeature

/// Contesta cuando la prueba lo suelta.
private struct GatedGroupsRepository: GroupsRepository {
    let gate = Gate<Page<GroupSummary>>()

    func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary> {
        try await gate.wait()
    }

    func group(id: GroupSummary.ID) async throws -> GroupDetail { throw AppError(.failed) }
    func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String { throw AppError(.failed) }
}

@MainActor
@Suite("Grupos: refrescar")
struct GroupsReloadTests {
    @Test func theIndicatorShowsOnlyWithoutData() async {
        let repository = GatedGroupsRepository()
        let model = GroupsViewModel(repository: repository)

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
        await repository.gate.answer(Page(nodes: GroupSummary.samples, pageInfo: .last))
        await load.value

        // Con datos, se quedan mientras llega lo nuevo (y si falla).
        load = Task { await model.load() }
        await repository.gate.requested()
        #expect(model.state.value?.items == GroupSummary.samples)
        await repository.gate.fail(AppError(.offline))
        await load.value
        #expect(model.state.value?.items == GroupSummary.samples)
    }
}
