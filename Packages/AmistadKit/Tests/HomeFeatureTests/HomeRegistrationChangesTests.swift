import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import HomeFeature

/// Inicio con «lo mío» que contesta la prueba.
private struct AnsweredHome: HomeRepository {
    let fake = FakeHomeRepository()
    let held = Gate<HomeMine>()

    func feed(from day: CalendarDay) async throws -> HomeFeed {
        try await fake.feed(from: day)
    }

    func mine() async throws -> HomeMine {
        try await held.wait()
    }
}

/// Registrarse o cancelar desde la app cambia «Tu próximo evento» sin reiniciar ni cambiar de sesión.
@MainActor
@Suite("Inicio: después de registrarme o cancelar")
struct HomeRegistrationChangesTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func makeModel(_ repository: any HomeRepository) -> HomeViewModel {
        HomeViewModel(
            repository: repository,
            session: session,
            registrationChanges: changes,
            inviteURL: URL(string: "https://somosamistad.org")!,
            now: { Sample.now }
        )
    }

    private func load(_ model: HomeViewModel, _ repository: AnsweredHome, answer: HomeMine) async {
        let loading = Task { await model.load() }
        await repository.held.requested()
        await repository.held.answer(answer)
        await loading.value
    }

    @Test func registeringReloadsTheNextEvent() async {
        let repository = AnsweredHome()
        let model = makeModel(repository)
        await load(model, repository, answer: HomeMine(me: .sample, registrations: []))
        #expect(model.content?.nextEvent == nil)
        let before = model.reloadKey

        // El registro avisa al recibir la respuesta: la pantalla vuelve a cargar con la llave nueva.
        changes.record()
        #expect(model.reloadKey != before)

        await load(model, repository, answer: .sample)
        #expect(model.content?.nextEvent?.title == "Retiro de jóvenes")
    }

    @Test func mineAskedBeforeAChangeIsDiscarded() async {
        let repository = AnsweredHome()
        let model = makeModel(repository)
        await load(model, repository, answer: .sample)

        // Se pidió antes de cancelar y llega después: no pisa lo que traerá la carga nueva.
        let loading = Task { await model.load() }
        await repository.held.requested()
        changes.record()
        await repository.held.answer(HomeMine(me: .sample, registrations: []))
        await loading.value
        #expect(model.mine == .sample)

        await load(model, repository, answer: HomeMine(me: .sample, registrations: []))
        #expect(model.mine?.registrations == [])
    }
}
