import AmistadCore
import Foundation
import Testing
@testable import EventsFeature

@MainActor
@Suite("Eventos: una carga cancelada")
struct EventsCancelledLoadTests {
    @Test func aCancelledLoadIsNotAnErrorAndIsAskedAgain() async {
        let repository = FakeEventsRepository()
        let model = EventsViewModel(repository: repository, now: { Sample.now })
        await repository.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.state == .loading, "No dice «No hay conexión»")

        await repository.setFailure(nil)
        await model.load()
        #expect(model.state.value != nil)
    }
}
