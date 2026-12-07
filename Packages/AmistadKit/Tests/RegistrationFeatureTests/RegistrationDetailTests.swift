import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Un registro cuya carga contesta la prueba; cancelar va al falso.
private struct HeldDetail: MyRegistrationsRepository {
    let fake = FakeRegistrationRepository()
    let details = Gate<RegistrationDetails>()

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await fake.registrations(scope)
    }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        try await details.wait()
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        try await fake.cancellationQuote(for: id)
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        try await fake.cancel(id, idempotencyKey: idempotencyKey)
    }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        try await fake.pay(request, idempotencyKey: idempotencyKey)
    }
}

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

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        try await fake.pay(request, idempotencyKey: idempotencyKey)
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
            makeKey: keys.make,
            now: { Sample.now }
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
        #expect(content.paid == "$500", "La pantalla lo pone junto a «Pagado»: sin repetir")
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
        #expect(content.balance == "$250", "La pantalla lo pone junto a «Por pagar»")
        #expect(content.payBy == "Paga antes del miércoles 16 de diciembre, 12:00 a.m.")
        #expect(content.paymentMethod == "En efectivo en la iglesia")
        #expect(content.terms == [
            "Mientras no pagues nada, puedes soltar tu apartado cuando quieras.",
            "Si cancelas hasta 7 días antes del evento, se devuelve el 100 %.",
            "Si cancelas hasta 2 días antes del evento, se devuelve el 50 %.",
            "Tu apartado conserva el precio con el que te registraste.",
        ])
        #expect(content.canCancel)
        #expect(content.ticketCount == 0)
    }

    @Test func aHoldPastItsDeadlineSaysSo() async throws {
        let model = RegistrationDetailViewModel(
            id: "r_2", registration: MyRegistration.samples[1], repository: FakeRegistrationRepository(),
            session: session, changes: changes, makeKey: keys.make, now: { Sample.date("2026-12-16T06:00:00Z") }
        )
        await model.load()
        let content = try #require(model.state.value)
        #expect(content.payBy == "Venció el plazo de pago (era el miércoles 16 de diciembre, 12:00 a.m.)")
        #expect(content.balance == "$250")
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
        #expect(changes.version == 1, "Pudo llegar: el registro y lo que muestra mis registros vuelven a cargar")

        await repository.setFailure(nil)
        await model.confirmCancellation()
        #expect(await repository.cancelRequests.map(\.key) == [Keys.key(1), Keys.key(1)], "Avisar no gasta la llave")
        #expect(changes.version == 2)
    }

    @Test func aLostAnswerShowsWhatTheAPIDid() async throws {
        let repository = FakeRegistrationRepository()
        let model = detail(repository: repository)
        await model.load()
        let before = model.reloadKey
        await repository.setFailure(AppError(.offline))
        await model.confirmCancellation()
        // La API sí lo canceló, pero la respuesta se perdió.
        await repository.setFailure(nil)
        _ = try await repository.cancel("r_1", idempotencyKey: Keys.key(1))

        #expect(model.reloadKey != before, "La pantalla vuelve a cargar")
        await model.load()
        #expect(model.state.value?.badge?.text == "Cancelado")
        #expect(model.state.value?.canCancel == false)
    }

    @Test func notActiveReloads() async {
        let repository = FakeRegistrationRepository()
        await repository.setCancellation(CancellationQuote(allowed: false, refusal: .notActive, refund: 0, refundPercent: 0))
        let model = detail(repository: repository)
        await model.load()

        await model.requestCancellation()
        #expect(model.dialog == .notice(title: "No se puede cancelar", message: "Este registro ya no está activo."))
        #expect(changes.version == 1, "Ya no está activo: el registro vuelve a cargar")

        let other = FakeRegistrationRepository()
        await other.setCancellation(CancellationQuote(allowed: true, refusal: nil, refund: 0, refundPercent: 0), refusal: .notActive)
        let cancelling = detail(repository: other)
        await cancelling.load()
        await cancelling.confirmCancellation()
        #expect(cancelling.dialog == .notice(title: "No se puede cancelar", message: "Este registro ya no está activo."))
        #expect(changes.version == 2)

        // Otras razones no cambian nada.
        let tooLate = FakeRegistrationRepository()
        await tooLate.setCancellation(CancellationQuote(allowed: false, refusal: .tooLate, refund: 0, refundPercent: 0))
        let late = detail(repository: tooLate)
        await late.load()
        await late.requestCancellation()
        #expect(changes.version == 2)
    }

    @Test func anOldLoadDoesNotReplaceTheCancellation() async throws {
        let repository = HeldDetail()
        let model = detail(repository: repository)
        let confirmed = RegistrationDetails.sample(MyRegistration.samples[0])
        let first = Task { await model.load() }
        await repository.details.requested()
        await repository.details.answer(confirmed)
        await first.value

        // Una carga sale, y mientras llega, se cancela.
        let stale = Task { await model.load() }
        await repository.details.requested()
        await model.confirmCancellation()
        #expect(model.state.value?.badge?.text == "Cancelado")
        await repository.details.answer(confirmed)
        await stale.value

        #expect(model.state.value?.badge?.text == "Cancelado", "La carga pedida antes de cancelar no se muestra")
    }

    @Test func termsSayWhatTheAPIDoes() {
        let base = RegistrationDetails.sample(MyRegistration.samples[1])
        func content(_ terms: RegistrationDetails.Terms, status: RegistrationStatus, paid: Int) -> RegistrationContent {
            RegistrationContent(RegistrationDetails(
                id: base.id, status: status, total: 50000, amountPaid: paid, balanceDue: 50000 - paid, payBy: nil,
                paymentMethod: .cash, attendees: base.attendees, terms: terms, tickets: [], event: base.event,
                sessionId: nil, createdAt: Sample.now, cancelledAt: nil
            ), now: Sample.now)
        }
        func terms(byAttendee: Bool, steps: [(Int, Int)]) -> RegistrationDetails.Terms {
            RegistrationDetails.Terms(
                cancelByAttendee: byAttendee,
                cancellationSteps: steps.map { RegistrationDetails.CancellationStep(untilHoursBefore: $0.0, refundPercent: $0.1) },
                paymentMethods: [.cash], payLaterEnabled: true, payBy: nil, depositRefundable: true, keepsPrice: true
            )
        }

        // Un apartado sin pagar se suelta aunque las reglas digan que solo cancela la iglesia.
        let churchOnly = content(terms(byAttendee: false, steps: []), status: .pendingPayment, paid: 0)
        #expect(churchOnly.terms == [
            "Mientras no pagues nada, puedes soltar tu apartado cuando quieras.",
            "Ya que pagues, solo la iglesia puede cancelarlo.",
            "Tu apartado conserva el precio con el que te registraste.",
        ])
        #expect(churchOnly.canCancel)

        // Un escalón de 0 horas es hasta que empieza el evento.
        let steps = content(terms(byAttendee: true, steps: [(48, 100), (0, 50)]), status: .confirmed, paid: 50000)
        #expect(steps.terms == [
            "Si cancelas hasta 2 días antes del evento, se devuelve el 100 %.",
            "Si cancelas antes de que empiece el evento, se devuelve el 50 %.",
        ])
        #expect(steps.paid == "$500")

        #expect(content(terms(byAttendee: true, steps: [(3, 0)]), status: .confirmed, paid: 0).terms == [
            "Si cancelas hasta 3 horas antes del evento, sin reembolso.",
            "Mientras no hayas pagado nada, puedes cancelar hasta que empiece el evento.",
        ])
        #expect(content(terms(byAttendee: false, steps: []), status: .confirmed, paid: 50000).terms
            == ["Solo la iglesia puede cancelar este registro."])
        #expect(content(terms(byAttendee: true, steps: []), status: .confirmed, paid: 50000).terms
            == ["Como ya pagaste, solo la iglesia puede cancelar este registro."])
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
