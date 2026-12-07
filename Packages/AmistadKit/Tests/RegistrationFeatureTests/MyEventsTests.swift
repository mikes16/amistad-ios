import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Mis registros, que contesta la prueba.
private struct HeldList: MyRegistrationsRepository {
    let lists = Gate<[MyRegistration]>()

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await lists.wait()
    }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        throw AppError(.failed)
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        throw AppError(.failed)
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        throw AppError(.failed)
    }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        throw AppError(.failed)
    }
}

@MainActor
@Suite("Registro: mis eventos y boletos")
struct MyEventsTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func myEvents(_ repository: any MyRegistrationsRepository) -> MyEventsViewModel {
        MyEventsViewModel(repository: repository, session: session, changes: changes, now: { Sample.now })
    }

    @Test func upcomingAndPast() async {
        let old = MyRegistration(id: "r_0", status: .confirmed, balanceDue: 0, event: MyRegistration.samples[0].event, tickets: [])
        let repository = FakeRegistrationRepository(past: [old])
        let model = myEvents(repository)
        #expect(model.state == .loading)

        await model.load()
        let rows = model.state.value ?? []
        #expect(rows.map(\.title) == ["Retiro de jóvenes", "Congreso de mujeres"])
        #expect(rows.map { $0.badge?.text } == ["Confirmado", "Pago pendiente"])
        #expect(rows.map(\.detail) == [nil, "Falta pagar $250"])

        model.scope = .past
        #expect(model.state == .loading, "Cada lista se carga cuando se ve")
        await model.load()
        #expect(model.state.value?.map(\.id) == ["r_0"])
        #expect(await repository.listRequests == [.upcoming, .past])

        model.scope = .upcoming
        #expect(model.state.value?.count == 2, "La otra lista se queda")
    }

    @Test func emptyFailedAndSignedOut() async {
        let empty = myEvents(FakeRegistrationRepository(upcoming: []))
        await empty.load()
        #expect(empty.state == .empty)

        let failing = myEvents(FakeRegistrationRepository(failing: true))
        await failing.load()
        #expect(failing.state == .failed(AppError(.offline)))

        session.isSignedIn = false
        #expect(empty.state == .empty)
        #expect(!empty.isSignedIn)
    }

    @Test func everyStatusHasItsBadge() {
        let event = MyRegistration.samples[0].event
        let badges = [RegistrationStatus.waitlisted, .cancelled, .expired, .unknown].map {
            StatusBadge(MyRegistration(id: "r", status: $0, balanceDue: 0, event: event, tickets: []))?.text
        }
        #expect(badges == ["Lista de espera", "Cancelado", "Vencido", nil])
        let cancelledEvent = RegisteredEvent(id: "e", title: event.title, startsOn: event.startsOn, endsOn: event.endsOn, cancelled: true)
        #expect(StatusBadge(MyRegistration(id: "r", status: .confirmed, balanceDue: 0, event: cancelledEvent, tickets: []))?.text
            == "Evento cancelado")
    }

    @Test func reloadsAfterRegisteringAndDiscardsWhatWasOld() async {
        let repository = HeldList()
        let model = myEvents(repository)
        let before = model.reloadKey

        let stale = Task { await model.load() }
        await repository.lists.requested()
        changes.record()
        await repository.lists.answer([])
        await stale.value
        #expect(model.reloadKey != before)
        #expect(model.state == .loading, "La lista pedida antes de registrarme no se muestra")

        let fresh = Task { await model.load() }
        await repository.lists.requested()
        await repository.lists.answer([MyRegistration.samples[0]])
        await fresh.value
        #expect(model.state.value?.map(\.id) == ["r_1"])
    }

    @Test func aListOfAnotherSessionIsDiscarded() async {
        let repository = HeldList()
        let model = myEvents(repository)

        let loading = Task { await model.load() }
        await repository.lists.requested()
        session.switchAccount()
        await repository.lists.answer(MyRegistration.samples)
        await loading.value

        #expect(model.state == .loading)
    }

    @Test func aHoldPastItsDeadlineSaysSo() async {
        let held = MyRegistration.samples[1]
        let late = MyRegistration(
            id: "r_3", status: .pendingPayment, balanceDue: 25000, event: held.event, tickets: [],
            payBy: Sample.date("2026-12-12T15:59:00Z")
        )
        let model = myEvents(FakeRegistrationRepository(upcoming: [held, late]))
        await model.load()
        #expect(model.state.value?.map(\.detail) == ["Falta pagar $250", "Venció el plazo de pago"],
                "La API todavía no lo marca vencido, pero la fecha ya pasó")
    }

    @Test func aCardHoldShowsItsClock() async throws {
        let held = MyRegistration.samples[1]
        let card = MyRegistration(
            id: "r_4", status: .pendingPayment, balanceDue: 50000, event: held.event, tickets: [],
            holdExpiresAt: Sample.now.addingTimeInterval(12 * 60)
        )
        let model = myEvents(FakeRegistrationRepository(upcoming: [card]))
        await model.load()
        let row = try #require(model.state.value?.first)
        #expect(row.detail == "Termina tu pago · quedan 12 min")
        #expect(row.detail(at: Sample.now.addingTimeInterval(5 * 60)) == "Termina tu pago · quedan 7 min", "El reloj avanza")
        #expect(row.detail(at: Sample.now.addingTimeInterval(13 * 60)) == "Venció el apartado")
    }

    @Test func theListOfThePreviousAccountIsNotShown() async {
        let model = myEvents(FakeRegistrationRepository())
        await model.load()
        #expect(model.state.value?.count == 2)

        session.switchAccount()
        #expect(model.state == .loading, "Sin volver a cargar, la lista de la cuenta anterior ya no se ve")
    }

    @Test func ticketsAreNumbered() {
        let model = TicketsViewModel(registration: MyRegistration.samples[0])
        #expect(model.navigationTitle == "Boletos")
        #expect(model.eventTitle == "Retiro de jóvenes")
        #expect(model.state.value?.map(\.label) == ["Boleto 1 de 2", "Pase 2 de 2"])
        #expect(model.state.value?.first?.time != nil)
        #expect(model.state.value?.last?.time == nil)

        let none = TicketsViewModel(registration: MyRegistration.samples[1])
        #expect(none.state == .empty)
        #expect(none.navigationTitle == "Boletos")
    }
}
