import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import HomeFeature

/// Inicio con «lo mío» que suelta la prueba.
private struct HeldHome: HomeRepository {
    let fake = FakeHomeRepository()
    let held = Gate<Void>()

    func feed(from day: CalendarDay) async throws -> HomeFeed {
        try await fake.feed(from: day)
    }

    func mine() async throws -> HomeMine {
        try await held.wait()
        return try await fake.mine()
    }
}

/// D: lo mío pedido con la sesión A que llega cuando ya es la sesión B se descarta.
@MainActor
@Suite("Inicio: cambiar de sesión con una respuesta en camino")
struct HomeSessionChangeTests {
    private func makeModel(_ repository: any HomeRepository, session: FixedSession) -> HomeViewModel {
        HomeViewModel(
            repository: repository,
            session: session,
            registrationChanges: RegistrationChangeCounter(),
            inviteURL: URL(string: "https://somosamistad.org")!,
            onConfig: { _ in },
            now: { Sample.now }
        )
    }

    @Test func mineOfTheOtherAccountIsDiscarded() async {
        let repository = HeldHome()
        let session = FixedSession(isSignedIn: true)
        let model = makeModel(repository, session: session)

        let loading = Task { await model.load() }
        await repository.held.requested()
        session.switchAccount()
        await repository.held.answer(())
        await loading.value

        #expect(model.state.value != nil)
        #expect(model.mine == nil)
        #expect(model.greeting == "Hola")
        #expect(model.accountName == nil)
    }

    @Test func mineOfAnEndedSessionIsNotShown() async {
        let session = FixedSession(isSignedIn: true)
        let model = makeModel(FakeHomeRepository(), session: session)
        await model.load()
        #expect(model.mine == .sample)

        session.switchAccount()

        #expect(model.mine == nil)
        #expect(model.greeting == "Hola")
        #expect(model.content?.nextEvent == nil)
    }
}
