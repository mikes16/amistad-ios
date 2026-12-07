import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Un registro cuya cancelación contesta la prueba.
private struct HeldCancellation: MyRegistrationsRepository {
    let fake = FakeRegistrationRepository()
    let quotes = Gate<CancellationQuote>()
    let outcomes = Gate<CancellationOutcome>()

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await fake.registrations(scope)
    }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        try await fake.registration(id: id)
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        try await quotes.wait()
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        try await outcomes.wait()
    }
}

@MainActor
@Suite("Registro: mi registro y cancelarlo")
struct RegistrationDetailTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let keys = Keys()

    private func detail(
        _ id: MyRegistration.ID = "r_1",
        repository: any MyRegistrationsRepository = FakeRegistrationRepository()
    ) -> RegistrationDetailViewModel {
        RegistrationDetailViewModel(
            id: id,
            registration: MyRegistration.samples.first { $0.id == id },
            repository: repository,
            session: session,
            changes: changes,
            makeKey: keys.make
        )
    }

    @Test func showsWhatTheRegistrationCarries() async throws {
        let model = detail()
        #expect(model.initialTitle == "Retiro de jóvenes")
        #expect(model.state == .loading)

        await model.load()

        let content = try #require(model.state.value)
        #expect(content.title == "Retiro de jóvenes")
        let start = try #require(CalendarDay(year: 2026, month: 12, day: 18).date)
        let end = try #require(CalendarDay(year: 2026, month: 12, day: 20).date)
        #expect(content.date == "\(Fmt.longDay(start)) al \(Fmt.longDayInSentence(end))")
        #expect(content.badge?.text == "Confirmado")
        #expect(content.people.map(\.name) == ["Ana López", "Luis Pérez"])
        #expect(content.people.map(\.amount) == ["$250", "$250"])
        #expect(content.total == "$500")
        #expect(content.paid == "$500 pagados")
        #expect(content.balance == nil)
        #expect(content.payBy == nil)
        #expect(content.paymentMethod == "Con tarjeta en la app")
        #expect(content.terms == [
            "Si cancelas hasta 7 días antes del evento, se devuelve el 100 %.",
            "Si cancelas hasta 2 días antes del evento, se devuelve el 50 %.",
        ])
        #expect(content.ticketCount == 2)
        #expect(content.canCancel)
    }

    @Test func aPendingRegistrationSaysWhatIsLeftAndUntilWhen() async throws {
        let model = detail("r_2")
        await model.load()

        let content = try #require(model.state.value)
        #expect(content.badge?.text == "Pago pendiente")
        #expect(content.paid == nil)
        #expect(content.balance == "Falta pagar $250")
        #expect(content.payBy == "Paga antes del \(Fmt.dayAndTimeInSentence(Sample.date("2026-12-16T06:00:00Z")))")
        #expect(content.paymentMethod == "En efectivo en la iglesia")
        #expect(content.terms.last == "Tu apartado conserva el precio con el que te registraste.")
        #expect(content.terms.contains("Mientras no hayas pagado nada, puedes cancelar hasta que empiece el evento."))
        #expect(content.ticketCount == 0)
    }

    @Test func aFailureAndAnotherSession() async {
        let failing = detail(repository: FakeRegistrationRepository(failing: true))
        await failing.load()
        #expect(failing.state == .failed(AppError(.offline)))

        let model = detail()
        await model.load()
        session.switchAccount()
        #expect(model.state == .loading, "El registro era de la otra cuenta")
    }

    // MARK: - Cancelar

    @Test func cancellingAsksFirstThenCancels() async throws {
        let repository = FakeRegistrationRepository()
        let model = detail(repository: repository)
        await model.load()

        await model.requestCancellation()
        #expect(model.dialog == .confirmCancellation(
            message: "Se liberan los lugares de todas las personas del registro. Te devolveremos $500 (100 %)."
        ))
        #expect(await repository.cancelRequests.isEmpty, "Todavía no confirma")

        model.dialog = nil
        await model.confirmCancellation()

        #expect(await repository.cancelRequests.map(\.id) == ["r_1"])
        #expect(await repository.cancelRequests.map(\.key) == [Keys.key(1)])
        #expect(model.dialog == .notice(
            title: "Cancelamos tu registro",
            message: "Te devolveremos $500. El reembolso puede tardar unos días."
        ))
        let content = try #require(model.state.value)
        #expect(content.badge?.text == "Cancelado")
        #expect(!content.canCancel)
        #expect(content.people.allSatisfy { $0.isInactive })
        #expect(content.ticketCount == 0)
        #expect(changes.version == 1, "Inicio, «Mis eventos» y la barra vuelven a cargar")
    }

    @Test func theQuoteCanSayNo() async {
        let repository = FakeRegistrationRepository()
        await repository.setCancellation(CancellationQuote(allowed: false, refusal: .tooLate, refund: 0, refundPercent: 0))
        let model = detail(repository: repository)
        await model.load()

        await model.requestCancellation()

        #expect(model.dialog == .notice(title: "No se puede cancelar", message: "Ya pasó el plazo para cancelar este registro."))
        #expect(await repository.cancelRequests.isEmpty)
    }

    @Test func everyRefusalHasItsText() {
        #expect(RegistrationDetailViewModel.text(for: .noRules).hasPrefix("Este registro solo lo puede cancelar la iglesia"))
        #expect(RegistrationDetailViewModel.text(for: .tooLate) == "Ya pasó el plazo para cancelar este registro.")
        #expect(RegistrationDetailViewModel.text(for: .started) == "El evento ya empezó.")
        #expect(RegistrationDetailViewModel.text(for: .notActive) == "Este registro ya no está activo.")
        #expect(RegistrationDetailViewModel.text(for: .unknown) == "Este registro no se puede cancelar desde la app.")
    }

    @Test func cancelCanStillBeRefused() async {
        let repository = FakeRegistrationRepository()
        await repository.setCancellation(CancellationQuote(allowed: true, refusal: nil, refund: 0, refundPercent: 0), refusal: .started)
        let model = detail("r_2", repository: repository)
        await model.load()

        await model.requestCancellation()
        #expect(model.dialog == .confirmCancellation(message: "Se liberan los lugares de todas las personas del registro."))
        await model.confirmCancellation()

        #expect(model.dialog == .notice(title: "No se puede cancelar", message: "El evento ya empezó."))
        #expect(model.state.value?.badge?.text == "Pago pendiente")
        #expect(changes.version == 0)
    }

    @Test func aFailedCancelKeepsTheKeyForTheRetry() async {
        let repository = FakeRegistrationRepository()
        let model = detail(repository: repository)
        await model.load()
        await repository.setFailure(AppError(.offline))

        await model.confirmCancellation()
        #expect(model.dialog == .notice(title: "No pudimos cancelar tu registro", message: AppError(.offline).message))
        #expect(changes.version == 0)

        await repository.setFailure(nil)
        await model.confirmCancellation()
        #expect(await repository.cancelRequests.map(\.key) == [Keys.key(1), Keys.key(1)])
        #expect(changes.version == 1)
    }

    @Test func aCancellationAnsweredInAnotherSessionIsNotShown() async {
        let repository = HeldCancellation()
        let model = detail(repository: repository)
        await model.load()

        let asking = Task { await model.requestCancellation() }
        await repository.quotes.requested()
        session.switchAccount()
        await repository.quotes.answer(CancellationQuote(allowed: true, refusal: nil, refund: 0, refundPercent: 0))
        await asking.value
        #expect(model.dialog == nil)

        let cancelling = Task { await model.confirmCancellation() }
        await repository.outcomes.requested()
        session.switchAccount()
        await repository.outcomes.answer(.notAllowed(.started))
        await cancelling.value
        #expect(model.dialog == nil)
        #expect(!model.isCancelling)
        #expect(changes.version == 0)
    }
}
