import AmistadCore
import Foundation
import Testing
@testable import AccountFeature

@MainActor
@Suite("Mi cuenta: una carga cancelada")
struct AccountCancelledLoadTests {
    @Test func aCancelledLoadIsNotAnErrorAndIsAskedAgain() async {
        let repository = FakeAccountRepository()
        let model = AccountViewModel(repository: repository, session: FakeAccountSession(isSignedIn: true), now: { Sample.now })
        await repository.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.state == .loading, "No dice «No hay conexión»")

        await repository.setFailure(nil)
        await model.load()
        #expect(model.state.value != nil)
    }
}
