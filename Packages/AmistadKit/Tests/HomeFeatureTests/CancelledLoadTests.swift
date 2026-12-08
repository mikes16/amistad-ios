import AmistadCore
import Foundation
import Testing
@testable import HomeFeature

/// Una carga cancelada (la pantalla dejó de verse) no es «No hay conexión» ni cuenta como hecha: lo que se veía se
/// queda, y al volver se pide de nuevo.
@MainActor
@Suite("Inicio: una carga cancelada")
struct HomeCancelledLoadTests {
    @Test func aCancelledLoadIsNotAnErrorAndIsAskedAgain() async {
        let repository = FakeHomeRepository()
        let model = HomeViewModel(
            repository: repository, session: FixedSession(isSignedIn: true), registrationChanges: RegistrationChangeCounter(), inviteURL: URL(string: "https://somosamistad.org")!,
            now: { Sample.now }
        )
        await repository.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.state == .loading, "No dice «No hay conexión»")

        await repository.setFailure(nil)
        await model.load()
        #expect(model.state == .loaded(.sample))
    }
}

/// Sin red en la puerta, Inicio solo pinta su error: si hay boletos guardados en el teléfono, desde ahí se llega a ellos.
@MainActor
@Suite("Inicio: los boletos guardados desde el error")
struct HomeSavedTicketsTests {
    private func model(_ repository: FakeHomeRepository, signedIn: Bool = true, saved: Bool) -> HomeViewModel {
        HomeViewModel(
            repository: repository, session: FixedSession(isSignedIn: signedIn), registrationChanges: RegistrationChangeCounter(),
            inviteURL: URL(string: "https://somosamistad.org")!,
            hasSavedTickets: { saved }, now: { Sample.now }
        )
    }

    @Test func withoutSignalAndWithSavedTicketsTheErrorLeadsToThem() async {
        let repository = FakeHomeRepository()
        let model = model(repository, saved: true)
        await repository.setFailure(URLError(.notConnectedToInternet))
        await model.load()
        #expect(model.state.error?.reason == .offline)
        #expect(model.offersSavedTickets)

        // Ya cargó: el acceso se va con el error.
        await repository.setFailure(nil)
        await model.load()
        #expect(!model.offersSavedTickets)
    }

    @Test func withoutSavedTicketsOrWithoutSessionThereIsNothingToOffer() async {
        let repository = FakeHomeRepository()
        await repository.setFailure(URLError(.notConnectedToInternet))
        let none = model(repository, saved: false)
        await none.load()
        #expect(!none.offersSavedTickets)
        let signedOut = model(repository, signedIn: false, saved: true)
        await signedOut.load()
        #expect(!signedOut.offersSavedTickets)
    }
}
