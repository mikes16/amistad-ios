import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Una hoja de pago que se queda abierta hasta que la prueba la cierra. Solo una (la `holding`, la primera si no
/// se dice): las demás se anotan y se cierran solas, para que una regresión haga fallar la prueba en vez de
/// dejarla esperando.
@MainActor
private final class HeldSheet: CardPaymentSheet {
    let results = Gate<CardSheetResult>()
    var isAvailable = true
    private(set) var presented: [String] = []
    private(set) var dismissals = 0
    private let holding: Int

    init(holding: Int = 1) {
        self.holding = holding
    }

    func present(clientSecret: String) async -> CardSheetResult {
        presented.append(clientSecret)
        guard presented.count == holding else { return .canceled }
        return (try? await results.wait()) ?? .canceled
    }

    func dismiss() {
        dismissals += 1
    }
}

/// La hora de la prueba: la mueve la prueba.
private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date = Sample.now

    var now: Date {
        lock.withLock { date }
    }

    func advance(minutes: Double) {
        lock.withLock { date = date.addingTimeInterval(minutes * 60) }
    }
}

/// Las esperas entre preguntas: no esperan, se cuentan, y la prueba puede hacer algo en una de ellas.
@MainActor
private final class Waits {
    private(set) var count = 0
    var onWait: (@MainActor (Int) -> Void)?

    func wait() {
        count += 1
        onWait?(count)
    }
}

/// Mis registros del falso, con puertas: lo que se pida (leer un registro, pagar) no contesta hasta que la
/// prueba lo suelta. Para cambiar de sesión mientras una respuesta viene en camino.
private final class GatedRegistrations: MyRegistrationsRepository {
    let base: FakeRegistrationRepository
    let reads: Gate<Void>?
    let pays: Gate<Void>?

    init(_ base: FakeRegistrationRepository, reads: Bool = false, pays: Bool = false) {
        self.base = base
        self.reads = reads ? Gate() : nil
        self.pays = pays ? Gate() : nil
    }

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await base.registrations(scope)
    }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        try await reads?.wait()
        return try await base.registration(id: id)
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        try await base.cancellationQuote(for: id)
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        try await base.cancel(id, idempotencyKey: idempotencyKey)
    }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        try await pays?.wait()
        return try await base.pay(request, idempotencyKey: idempotencyKey)
    }
}

/// Lo que se ve en el paso de pago en cada espera entre preguntas a la API.
@MainActor
private final class CheckoutLog {
    var model: RegistrationFlowViewModel?
    var states: [RegistrationFlowViewModel.CheckoutState?] = []
    /// Si en ese momento se podía cerrar, pagar o cancelar (no: algo está en curso).
    var idle: [Bool] = []

    func record() {
        states.append(model?.checkoutState)
        idle.append(model.map { !$0.isWorking } ?? true)
    }
}

/// Un pago de un registro, para armar estados que el falso no arma solo.
private func payment(
    _ id: String,
    _ status: RegistrationDetails.Payment.Status,
    amount: Int = 50000,
    secret: String? = nil,
    reason: String? = nil
) -> RegistrationDetails.Payment {
    RegistrationDetails.Payment(id: id, status: status, amount: amount, isDeposit: false, clientSecret: secret, failureReason: reason)
}

@MainActor
@Suite("Pago con tarjeta: el cobro y la confirmación")
struct CardCheckoutTests {
    private let session = FixedSession(isSignedIn: true)
    private let clock = TestClock()
    private let waits = Waits()
    private let submitted = SubmittedCardPayments()

    private func checkout(
        _ repository: any MyRegistrationsRepository,
        sheet: any CardPaymentSheet,
        sleep: (@Sendable (Duration) async throws -> Void)? = nil
    ) -> CardCheckout {
        let waits = waits
        let clock = clock
        return CardCheckout(
            registrations: repository,
            sheet: sheet,
            session: session,
            submitted: submitted,
            timing: CardCheckout.Timing(pollInterval: .seconds(1), confirmationAttempts: 4, secretAttempts: 3, failureChecks: 2),
            sleep: sleep ?? { _ in await waits.wait() },
            now: { clock.now }
        )
    }

    /// Un registro de $500 con tarjeta, apartado 15 minutos, recién creado en el falso.
    private func hold(_ repository: FakeRegistrationRepository, deposit: Bool = false) async throws -> RegistrationDetails {
        let request = RegistrationRequest(
            quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1", "p_2"]),
            expectedTotal: 50000,
            payment: deposit ? .depositByCard(.cash) : .card
        )
        guard case .registered(let registration) = try await repository.register(request, idempotencyKey: UUID()) else {
            throw AppError(.failed)
        }
        return registration
    }

    @Test func aCompletedSheetIsNotPaidUntilTheAPISaysSo() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.confirmPayment(registration.id, afterReads: 1)
        let sheet = PreviewCardSheet(results: [.completed])

        let outcome = await checkout(repository, sheet: sheet).pay(registration)

        #expect(sheet.presented == ["pi_r_new_1_secret"])
        guard case .paid(let paid) = outcome else {
            Issue.record("Debía quedar pagado: \(outcome)")
            return
        }
        #expect(paid.status == .confirmed)
        #expect(await repository.detailRequests == ["r_new_1"], "Una pregunta bastó")
    }

    @Test func aLateConfirmationStillArrives() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.confirmPayment(registration.id, afterReads: 3)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        guard case .paid = outcome else {
            Issue.record("Debía quedar pagado: \(outcome)")
            return
        }
        #expect(await repository.detailRequests.count == 3)
        #expect(waits.count == 3)
    }

    @Test func aConfirmationThatNeverArrivesIsProcessing() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let checkout = checkout(repository, sheet: PreviewCardSheet(results: [.completed]))

        let outcome = await checkout.pay(registration)

        guard case .processing(let pending) = outcome else {
            Issue.record("Debía seguir confirmándose: \(outcome)")
            return
        }
        #expect(await repository.detailRequests.count == 4, "Se pregunta hasta el tope, no para siempre")
        #expect(checkout.isConfirming(pending.payment), "No se ofrece pagar otra vez mientras el cobro siga pendiente")
    }

    @Test func aDepositLeavesItSetAside() async throws {
        let repository = FakeRegistrationRepository(pricing: {
            var pricing = FakeRegistrationRepository.Pricing.retreat
            pricing.deposit = 10000
            return pricing
        }(), upcoming: [])
        let registration = try await hold(repository, deposit: true)
        #expect(registration.payment?.isDeposit == true)
        #expect(registration.payment?.amount == 10000)
        await repository.confirmPayment(registration.id, afterReads: 1)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        guard case .paid(let paid) = outcome else {
            Issue.record("Debía quedar pagado el anticipo: \(outcome)")
            return
        }
        #expect(paid.status == .pendingPayment)
        #expect(paid.balanceDue == 40000)
        #expect(paid.holdExpiresAt == nil)
    }

    @Test func closingOrFailingTheSheetIsNotPaid() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let canceled = await checkout(repository, sheet: PreviewCardSheet(results: [.canceled])).pay(registration)
        #expect(canceled == .notPaid(registration, .canceled))
        #expect(await repository.detailRequests.isEmpty, "Cerrar la hoja no cobra: no se pregunta")

        let failed = await checkout(repository, sheet: PreviewCardSheet(results: [.failed(message: "Tarjeta vencida")])).pay(registration)
        #expect(failed == .notPaid(registration, .failed("Tarjeta vencida")))
        #expect(await repository.detailRequests.count == 2, "Antes de decir que no se pagó, se pregunta unas pocas veces")
        #expect(!submitted.isConfirming(registration.payment))
    }

    @Test func aDeclineAfterTheSheetIsNotPaid() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.declinePayment(registration.id, reason: "insufficient_funds", afterReads: 2)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        guard case .notPaid(_, .declined(let reason)) = outcome else {
            Issue.record("Debía quedar rechazado: \(outcome)")
            return
        }
        #expect(reason == "insufficient_funds")
    }

    @Test func aRetryableDeclineAfterTheSheetIsNotPaid() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.declinePayment(registration.id, retryable: true, afterReads: 1)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        guard case .notPaid(_, .declined) = outcome else {
            Issue.record("Debía quedar rechazado, no seguir confirmando: \(outcome)")
            return
        }
        #expect(await repository.detailRequests.count == 1)
    }

    @Test func aRetryableDeclineOpensTheSheetAgain() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.declinePayment(registration.id, retryable: true, afterReads: 1)
        let declined = try await repository.registration(id: registration.id)
        #expect(declined.payment?.status == .failed)
        let sheet = PreviewCardSheet(results: [.canceled])

        let outcome = await checkout(repository, sheet: sheet).pay(declined)

        #expect(sheet.presented == ["pi_r_new_1_secret"], "El mismo pago, otra vez")
        #expect(outcome == .notPaid(declined, .canceled))
    }

    @Test func theSecretCanArriveLater() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.setSecretDelay(reads: 2)
        let registration = try await hold(repository)
        #expect(registration.payment?.clientSecret == nil)
        let sheet = PreviewCardSheet(results: [.canceled])

        _ = await checkout(repository, sheet: sheet).pay(registration)

        #expect(sheet.presented == ["pi_r_new_1_secret"])
        #expect(await repository.detailRequests.count == 2)
    }

    @Test func aSecretThatNeverArrivesDoesNotOpenTheSheet() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.setSecretDelay(reads: 99)
        let registration = try await hold(repository)
        let sheet = PreviewCardSheet()

        let outcome = await checkout(repository, sheet: sheet).pay(registration)

        guard case .notPaid(_, .unavailable) = outcome else {
            Issue.record("Debía quedar sin pago: \(outcome)")
            return
        }
        #expect(sheet.presented.isEmpty)
        #expect(await repository.detailRequests.count == 3, "Hasta el tope")
    }

    @Test func aDeclineThatCannotBeRetriedDoesNotOpenTheSheet() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        // Stripe ya rechazó este pago y no deja reintentarlo: la API ya no da su `clientSecret`.
        let declined = registration.replacing(payment: payment("pay_r_new_1", .failed, reason: "card_declined"))
        let sheet = PreviewCardSheet()

        let outcome = await checkout(repository, sheet: sheet).pay(declined)

        #expect(outcome == .notPaid(declined, .declined(reason: "card_declined")))
        #expect(sheet.presented.isEmpty)
        #expect(await repository.detailRequests.isEmpty, "No se espera un `clientSecret` que no va a llegar")
    }

    @Test func anEmptySecretIsNoSecret() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let empty = registration.replacing(payment: payment("pay_r_new_1", .pending, secret: ""))
        await repository.put(empty)
        let sheet = PreviewCardSheet()

        let outcome = await checkout(repository, sheet: sheet).pay(empty)

        #expect(outcome == .notPaid(empty, .unavailable))
        #expect(sheet.presented.isEmpty, "La hoja no se abre sin con qué cobrar")
    }

    /// Con la misma llave, la API contesta el registro como está ahora: si ya cambió, no se abre la hoja ni se
    /// pregunta nada.
    @Test func aRegistrationThatAlreadyChangedDoesNotOpenTheSheet() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let sheet = PreviewCardSheet()
        let checkout = checkout(repository, sheet: sheet)

        let confirmed = registration.replacing(status: .confirmed, amountPaid: 50000, balanceDue: 0, holdExpiresAt: .some(nil),
                                               payment: payment("pay_r_new_1", .succeeded))
        #expect(await checkout.pay(confirmed) == .paid(confirmed))

        let expired = registration.replacing(status: .expired, holdExpiresAt: .some(nil), payment: payment("pay_r_new_1", .cancelled))
        #expect(await checkout.pay(expired) == .expired(expired, afterPaying: false))

        let cancelled = registration.replacing(status: .cancelled, holdExpiresAt: .some(nil), payment: payment("pay_r_new_1", .cancelled))
        #expect(await checkout.pay(cancelled) == .expired(cancelled, afterPaying: false))

        for status in [RegistrationStatus.waitlisted, .unknown] {
            let other = registration.replacing(status: status)
            #expect(await checkout.pay(other) == .notPayable(other), "\(status) no es un apartado: no se cobra")
        }

        #expect(sheet.presented.isEmpty)
        #expect(await repository.detailRequests.isEmpty)
    }

    @Test func anotherPaymentDoesNotCount() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        // Mientras se confirma, la API muestra otro pago, rechazado: no es el que se cobró.
        await repository.replace(registration.replacing(payment: payment("pay_otro", .failed, reason: "card_declined")), afterReads: 1)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        guard case .processing = outcome else {
            Issue.record("El rechazo de otro pago no dice nada del que se cobró: \(outcome)")
            return
        }
        #expect(await repository.detailRequests.count == 4)
    }

    // MARK: - La hoja falla: se le pregunta a la API

    @Test func aFailedSheetWhoseChargeWentThroughIsPaid() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.confirmPayment(registration.id, afterReads: 2)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.failed(message: "Se perdió la conexión")]))
            .pay(registration)

        guard case .paid(let paid) = outcome else {
            Issue.record("El cobro salió antes de fallar la hoja: \(outcome)")
            return
        }
        #expect(paid.status == .confirmed)
        #expect(await repository.detailRequests.count == 2)
    }

    @Test func aFailedSheetWithNothingNewIsNotPaid() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let sheet = PreviewCardSheet(results: [.failed(message: "Se perdió la conexión")])

        let outcome = await checkout(repository, sheet: sheet).pay(registration)

        #expect(outcome == .notPaid(registration, .failed("Se perdió la conexión")))
        #expect(await repository.detailRequests.count == 2, "Pocas veces, no hasta el tope de la confirmación")
        #expect(!submitted.isConfirming(registration.payment), "Se puede pagar otra vez")
    }

    @Test func aFailedSheetWhoseHoldExpiredSaysSo() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.expireHold(registration.id, afterReads: 1)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.failed(message: "Se perdió la conexión")]))
            .pay(registration)

        guard case .expired(let expired, afterPaying: false) = outcome else {
            Issue.record("Debía decir que venció: \(outcome)")
            return
        }
        #expect(expired.status == .expired)
    }

    @Test func aFailedSheetAfterTheHoldPassedSaysItExpired() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let sheet = HeldSheet()
        let checkout = checkout(repository, sheet: sheet)

        let paying = Task { await checkout.pay(registration) }
        await sheet.results.requested()
        clock.advance(minutes: 16)
        await sheet.results.answer(.failed(message: "Se perdió la conexión"))

        // La API todavía no lo marca vencido (lo hace cada minuto), pero ya pasó la hora: no se ofrece pagar.
        #expect(await paying.value == .expired(registration, afterPaying: false))
    }

    @Test func anotherSessionWhileCheckingAFailedSheet() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.confirmPayment(registration.id, afterReads: 1)
        let gated = GatedRegistrations(repository, reads: true)
        let checkout = checkout(gated, sheet: PreviewCardSheet(results: [.failed(message: "Se perdió la conexión")]))

        let paying = Task { await checkout.pay(registration) }
        await gated.reads?.requested()
        session.switchAccount()
        await gated.reads?.answer(())

        #expect(await paying.value == .sessionChanged, "Lo que dice la API llegó con otra sesión: no se muestra")
    }

    // MARK: - Una espera cancelada no es otra sesión

    @Test func aCancelledWaitBeforeTheSheetIsNotPaid() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.setSecretDelay(reads: 1)
        let registration = try await hold(repository)
        let sheet = PreviewCardSheet()

        let outcome = await checkout(repository, sheet: sheet, sleep: { _ in throw CancellationError() }).pay(registration)

        #expect(outcome == .notPaid(registration, .canceled))
        #expect(sheet.presented.isEmpty)
    }

    @Test func aCancelledWaitWithAnotherSessionIsAnotherSession() async throws {
        let waits = waits
        waits.onWait = { [session] _ in session.switchAccount() }
        let cancelledWithAnotherSession: @Sendable (Duration) async throws -> Void = { _ in
            await waits.wait()
            throw CancellationError()
        }

        // Antes de la hoja.
        let waiting = FakeRegistrationRepository(upcoming: [])
        await waiting.setSecretDelay(reads: 1)
        let unopened = try await hold(waiting)
        let sheet = PreviewCardSheet()
        #expect(await checkout(waiting, sheet: sheet, sleep: cancelledWithAnotherSession).pay(unopened) == .sessionChanged)
        #expect(sheet.presented.isEmpty)

        // Después de la hoja: no es «procesando» de la otra cuenta.
        let confirming = FakeRegistrationRepository(upcoming: [])
        let paid = try await hold(confirming)
        let outcome = await checkout(confirming, sheet: PreviewCardSheet(results: [.completed]), sleep: cancelledWithAnotherSession)
            .pay(paid)
        #expect(outcome == .sessionChanged)
    }

    @Test func aCancelledWaitAfterTheSheetIsProcessing() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed]), sleep: { _ in throw CancellationError() })
            .pay(registration)

        #expect(outcome == .processing(registration), "La hoja terminó: se está confirmando, no cambió la sesión")
        #expect(submitted.isConfirming(registration.payment))
    }

    // MARK: - El apartado vence

    @Test func anExpiredHoldDoesNotOpenTheSheet() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        clock.advance(minutes: 16)
        let sheet = PreviewCardSheet()

        let outcome = await checkout(repository, sheet: sheet).pay(registration)

        #expect(outcome == .expired(registration, afterPaying: false))
        #expect(sheet.presented.isEmpty)
    }

    @Test func theHoldExpiresWithTheSheetOpen() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let sheet = HeldSheet()
        let checkout = checkout(repository, sheet: sheet)

        let paying = Task { await checkout.pay(registration) }
        await sheet.results.requested()
        clock.advance(minutes: 16)
        await sheet.results.answer(.canceled)
        let outcome = await paying.value

        #expect(outcome == .expired(registration, afterPaying: false), "No se ofrece «Pagar ahora» con el apartado vencido")
    }

    @Test func theHoldExpiresWhileConfirming() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.expireHold(registration.id, afterReads: 2)

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        guard case .expired(let expired, let afterPaying) = outcome else {
            Issue.record("Debía vencer: \(outcome)")
            return
        }
        #expect(expired.status == .expired)
        #expect(afterPaying, "El cobro pudo entrar tarde: la API lo confirma si hay lugar o lo devuelve")
    }

    // MARK: - Otra sesión

    @Test func anotherSessionWhileWaitingForTheSecret() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.setSecretDelay(reads: 2)
        let registration = try await hold(repository)
        let sheet = PreviewCardSheet()
        waits.onWait = { [session] _ in session.switchAccount() }

        let outcome = await checkout(repository, sheet: sheet).pay(registration)

        #expect(outcome == .sessionChanged)
        #expect(sheet.presented.isEmpty)
    }

    @Test func anotherSessionWithTheSheetOpen() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        let sheet = HeldSheet()
        let checkout = checkout(repository, sheet: sheet)

        let paying = Task { await checkout.pay(registration) }
        await sheet.results.requested()
        session.switchAccount()
        await sheet.results.answer(.completed)

        #expect(await paying.value == .sessionChanged)
        #expect(await repository.detailRequests.isEmpty, "No se pregunta por el registro de la otra cuenta")
    }

    @Test func anotherSessionWhileReadingTheSecret() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.setSecretDelay(reads: 1)
        let registration = try await hold(repository)
        let gated = GatedRegistrations(repository, reads: true)
        let sheet = PreviewCardSheet()
        let checkout = checkout(gated, sheet: sheet)

        let paying = Task { await checkout.pay(registration) }
        await gated.reads?.requested()
        session.switchAccount()
        await gated.reads?.answer(())

        #expect(await paying.value == .sessionChanged)
        #expect(sheet.presented.isEmpty, "El `clientSecret` llegó con otra sesión: no se abre la hoja")
    }

    @Test func anotherSessionWhileReadingTheConfirmation() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.confirmPayment(registration.id, afterReads: 1)
        let gated = GatedRegistrations(repository, reads: true)
        let checkout = checkout(gated, sheet: PreviewCardSheet(results: [.completed]))

        let paying = Task { await checkout.pay(registration) }
        await gated.reads?.requested()
        session.switchAccount()
        await gated.reads?.answer(())

        #expect(await paying.value == .sessionChanged, "La confirmación llegó con otra sesión: no se muestra")
    }

    @Test func anotherSessionWhileConfirming() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let registration = try await hold(repository)
        await repository.confirmPayment(registration.id, afterReads: 3)
        waits.onWait = { [session] count in if count == 2 { session.switchAccount() } }

        let outcome = await checkout(repository, sheet: PreviewCardSheet(results: [.completed])).pay(registration)

        #expect(outcome == .sessionChanged)
        #expect(await repository.detailRequests.count == 1)
    }
}

@MainActor
@Suite("Pago con tarjeta: registrarse y pagar")
struct CardRegistrationTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let keys = Keys()
    private let clock = TestClock()

    private func flow(
        _ repository: FakeRegistrationRepository,
        sheet: any CardPaymentSheet,
        registrations: (any MyRegistrationsRepository)? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }
    ) -> RegistrationFlowViewModel {
        let clock = clock
        let registrations = registrations ?? repository
        return RegistrationFlowViewModel(
            event: .retreat,
            repository: repository,
            registrations: registrations,
            session: session,
            changes: changes,
            checkout: CardCheckout(
                registrations: registrations,
                sheet: sheet,
                session: session,
                submitted: SubmittedCardPayments(),
                timing: CardCheckout.Timing(pollInterval: .seconds(1), confirmationAttempts: 3, secretAttempts: 2, failureChecks: 2),
                sleep: sleep,
                now: { clock.now }
            ),
            makeKey: keys.make,
            now: { clock.now }
        )
    }

    /// El apartado que la API crea para Ana y Luis con tarjeta (`r_new_1`), como si la respuesta se hubiera
    /// perdido: la prueba decide qué contesta después. Se arma en otro falso, para que Ana y Luis no aparezcan ya
    /// con lugar.
    private func createdHold(_ repository: FakeRegistrationRepository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])) async throws -> RegistrationDetails {
        let request = RegistrationRequest(
            quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1", "p_2"]),
            expectedTotal: 50000,
            payment: .card
        )
        guard case .registered(let registration) = try await repository.register(request, idempotencyKey: UUID()) else {
            throw AppError(.failed)
        }
        return registration
    }

    /// Hasta el resumen de un evento que se paga con tarjeta, para Ana y Luis.
    private func summary(_ repository: FakeRegistrationRepository, sheet: any CardPaymentSheet) async -> RegistrationFlowViewModel {
        let model = flow(repository, sheet: sheet)
        await model.loadFamily()
        model.toggle("p_2")
        await model.continueFromPeople()
        return model
    }

    @Test func payingByCardConfirmsTheRegistration() async throws {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        await repository.confirmPayment("r_new_1", afterReads: 1)
        let sheet = PreviewCardSheet(results: [.completed])
        let model = await summary(repository, sheet: sheet)
        #expect(model.payment == .card)
        #expect(model.confirmTitle == "Pagar $500")

        await model.confirm()

        let sent = try #require(await repository.registerRequests.first)
        #expect(sent.request.payment == .card)
        #expect(sheet.presented == ["pi_r_new_1_secret"])
        #expect(model.step == .done)
        #expect(model.result?.message == "Tu registro está confirmado.")
        #expect(changes.version == 2, "Al apartar y al confirmarse")
    }

    @Test func closingTheSheetLeavesItSetAside() async throws {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let sheet = PreviewCardSheet(results: [.canceled, .completed])
        let model = await summary(repository, sheet: sheet)

        await model.confirm()

        #expect(model.step == .payment)
        #expect(model.checkoutState == .notPaid(message: nil))
        #expect(model.canPayAgain)
        #expect(model.payTitle == "Pagar $500")
        #expect(model.holdText(at: clock.now) == "Tu lugar está apartado hasta las 10:15 a.m. · quedan 15 min")
        #expect(model.holdText(at: Sample.now.addingTimeInterval(14 * 60 + 30)) == "Tu lugar está apartado hasta las 10:15 a.m. · queda menos de 1 min")
        #expect(model.holdText(at: Sample.now.addingTimeInterval(16 * 60)) == "Venció el apartado.")
        #expect(changes.version == 1, "El registro ya existe, apartado")

        // «Pagar ahora»: el mismo pago, por `payRegistration`.
        await repository.confirmPayment("r_new_1", afterReads: 1)
        await model.payAgain()

        #expect(await repository.payRequests.map(\.request) == [PayRequest(registrationId: "r_new_1", expectedBalanceDue: 50000)])
        #expect(sheet.presented == ["pi_r_new_1_secret", "pi_r_new_1_secret"], "La misma hoja, el mismo pago")
        #expect(model.step == .done)
    }

    @Test func aFailedSheetSaysWhy() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.failed(message: "No se pudo conectar con el banco")]))

        await model.confirm()

        #expect(model.checkoutState == .notPaid(message: "No se pudo conectar con el banco."))
    }

    @Test func aConfirmationThatTakesTooLongIsNotPaidAgain() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.completed]))

        await model.confirm()

        #expect(model.checkoutState == .processing)
        #expect(!model.canPayAgain, "Nunca se ofrece pagar otra vez mientras se confirma")
        await model.payAgain()
        #expect(await repository.payRequests.isEmpty)
    }

    @Test func tappingPayTwiceOpensOneSheet() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        // La primera hoja (al registrarse) se cierra sola; la de «Pagar ahora» se queda abierta.
        let sheet = HeldSheet(holding: 2)
        let model = flow(repository, sheet: sheet)
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()
        #expect(model.canPayAgain)

        let one = Task { await model.payAgain() }
        let two = Task { await model.payAgain() }
        await sheet.results.requested()
        #expect(!model.canPayAgain)
        await sheet.results.answer(.canceled)
        await one.value
        await two.value

        #expect(await repository.payRequests.count == 1)
        #expect(sheet.presented.count == 2, "La primera y una sola más")
    }

    @Test func anExpiredHoldOffersToStartOver() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled]))
        await model.confirm()
        clock.advance(minutes: 16)

        await model.payAgain()
        // El falso todavía lo tiene apartado: `payRegistration` lo reabre y la hoja no se abre, venció.
        guard case .ended(let message) = model.checkoutState else {
            Issue.record("Debía vencer: \(String(describing: model.checkoutState))")
            return
        }
        #expect(message == "Venció el apartado antes de que se pagara. Los lugares quedaron libres; puedes empezar de nuevo.")

        await model.startOver()
        #expect(await repository.cancelRequests.map(\.id) == ["r_new_1"], "Suelta el apartado que la API todavía guarda")
        #expect(model.step == .people)
        #expect(model.checkoutState == nil)
        #expect(model.selected == ["p_1", "p_2"], "Las mismas personas, ya sin lugar")
    }

    @Test func payAgainAnswersEveryBranch() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled, .canceled]))
        await model.confirm()

        await repository.enqueuePay(.paymentFailed(declineCode: nil, message: "Stripe no aceptó el cobro"))
        await model.payAgain()
        #expect(model.checkoutState == .notPaid(message: "Stripe no aceptó el cobro."))

        await repository.enqueuePay(.paymentMethodNotAllowed)
        await model.payAgain()
        #expect(model.checkoutState == .notPaid(message: "Este registro ya no se puede pagar con tarjeta. Paga en la iglesia."))

        await repository.enqueuePay(.priceChanged(newTotal: 60000, newBalanceDue: 60000))
        await model.payAgain()
        #expect(model.checkoutState == .notPaid(message: "El precio cambió: ahora falta pagar $600. Revisa y paga de nuevo."))

        // Confirma otra vez con el saldo nuevo.
        await model.payAgain()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [50000, 50000, 50000, 60000])

        await repository.enqueuePay(.holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        await model.payAgain()
        #expect(model.checkoutState == .ended(message: "Venció el apartado. Empieza el registro de nuevo."))
    }

    @Test func cancellingTheHoldReleasesThePlaces() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled]))
        await model.confirm()

        await model.cancelHold()

        #expect(await repository.cancelRequests.map(\.id) == ["r_new_1"])
        #expect(model.checkoutState == .cancelled)
        #expect(changes.version == 2)
    }

    // MARK: - La API contesta el registro como está ahora

    @Test func aRepeatedAnswerThatEndedOffersToStartOver() async throws {
        let cases: [(RegistrationStatus, String)] = [
            (.expired, "Venció el apartado antes de que se pagara. Los lugares quedaron libres; puedes empezar de nuevo."),
            (.cancelled, "Este registro se canceló y los lugares quedaron libres. Puedes empezar de nuevo."),
        ]
        for (status, message) in cases {
            let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
            let created = try await createdHold()
            // Se confirma otra vez con la misma llave: la API contesta el registro como está ahora.
            await repository.enqueue(.registered(created.replacing(
                status: status, balanceDue: 0, holdExpiresAt: .some(nil), payment: payment("pay_r_new_1", .cancelled)
            )))
            let sheet = PreviewCardSheet()
            let model = await summary(repository, sheet: sheet)

            await model.confirm()

            #expect(model.step == .payment, "\(status)")
            #expect(model.checkoutState == .ended(message: message))
            #expect(model.result == nil, "Nada de «Tu registro está confirmado»")
            #expect(sheet.presented.isEmpty)

            await model.startOver()
            #expect(model.step == .people)
            #expect(await repository.cancelRequests.isEmpty, "Ya no ocupa lugares: no hay nada que soltar")
        }
    }

    @Test func aRepeatedAnswerIsDoneOnlyIfItIs() async throws {
        let cases: [(RegistrationStatus, String, String, Bool)] = [
            (.confirmed, "¡Listo!", "Tu registro está confirmado.", true),
            (.waitlisted, "Lista de espera", "Quedaste en la lista de espera.", false),
            (.unknown, "Revisa tu registro", "No sabemos cómo quedó tu registro. Revísalo en «Mis eventos».", false),
        ]
        for (status, title, message, isDone) in cases {
            let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
            let created = try await createdHold()
            await repository.enqueue(.registered(created.replacing(status: status, holdExpiresAt: .some(nil))))
            let sheet = PreviewCardSheet()
            let model = await summary(repository, sheet: sheet)

            await model.confirm()

            #expect(model.step == .done, "\(status)")
            #expect(model.result?.title == title)
            #expect(model.result?.message == message)
            #expect(model.result?.isDone == isDone)
            #expect(sheet.presented.isEmpty, "\(status): no se cobra")
        }
    }

    @Test func aRepeatedPayAnswerThatIsNotAHoldIsShownAsItIs() async throws {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let sheet = PreviewCardSheet(results: [.canceled])
        let model = await summary(repository, sheet: sheet)
        await model.confirm()
        #expect(model.canPayAgain)

        // «Pagar ahora» con la misma llave: la API contesta el registro como está ahora, en lista de espera.
        let created = try await createdHold()
        await repository.enqueuePay(.registration(created.replacing(status: .waitlisted, holdExpiresAt: .some(nil))))
        await model.payAgain()

        #expect(model.step == .done)
        #expect(model.result?.title == "Lista de espera")
        #expect(model.result?.isDone == false)
        #expect(sheet.presented.count == 1, "No se cobra lo que no es un apartado")
    }

    @Test func everyStatusHasItsDoneText() async throws {
        let created = try await createdHold()
        func done(_ status: RegistrationStatus, hold: Bool = false) -> DoneContent {
            DoneContent(created.replacing(status: status, holdExpiresAt: hold ? created.holdExpiresAt : .some(nil)))
        }
        #expect(done(.confirmed).title == "¡Listo!")
        #expect(done(.pendingPayment).title == "¡Listo!")
        #expect(done(.pendingPayment).message.hasPrefix("Apartamos tus lugares. Paga $500 en la iglesia"))
        #expect(done(.pendingPayment, hold: true).title == "Falta pagar", "Un apartado de tarjeta sin pagar no está listo")
        #expect(done(.pendingPayment, hold: true).isDone == false)
        #expect(done(.expired).message == "Venció el apartado y los lugares quedaron libres.")
        #expect(done(.cancelled).message == "Este registro se canceló y los lugares quedaron libres.")
        for status in [RegistrationStatus.pendingPayment, .waitlisted, .expired, .cancelled, .unknown] {
            #expect(done(status, hold: status == .pendingPayment).message != "Tu registro está confirmado.", "\(status)")
        }
    }

    // MARK: - Lo que protege el dinero

    @Test func aChangedPriceKeepsWhatWasPaid() async throws {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let created = try await createdHold()
        // Ya se habían pagado $100 de este registro.
        let partlyPaid = created.replacing(amountPaid: 10000, balanceDue: 40000,
                                           payment: payment("pay_r_new_1", .pending, amount: 40000, secret: "pi_r_new_1_secret"))
        await repository.put(partlyPaid)
        await repository.enqueue(.registered(partlyPaid))
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled, .canceled]))
        await model.confirm()
        #expect(model.payTitle == "Pagar $400")

        await repository.enqueuePay(.priceChanged(newTotal: 60000, newBalanceDue: 50000))
        await model.payAgain()
        #expect(model.checkoutState == .notPaid(message: "El precio cambió: ahora falta pagar $500. Revisa y paga de nuevo."))
        #expect(model.payTitle == "Pagar $500", "Lo que la API dice que se debe")

        await model.payAgain()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [40000, 50000])
    }

    @Test func aPaymentAtTheDoorMeanwhileIsWhatIsOwedNow() async throws {
        // El apartado de $500 sin nada pagado; mientras la hoja estaba cerrada, alguien pagó $200 en la puerta. La API no
        // cobra $500: contesta `priceChanged` con el mismo total y lo que se debe ahora. Antes la app restaba del total lo
        // pagado que tenía (nada), volvía a pedir $500 y la API contestaba lo mismo, para siempre.
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled, .canceled]))
        await model.confirm()
        #expect(model.payTitle == "Pagar $500")

        await repository.enqueuePay(.priceChanged(newTotal: 50000, newBalanceDue: 30000))
        await model.payAgain()
        #expect(model.checkoutState == .notPaid(message: "Lo que debes cambió: ahora falta pagar $300. Revisa y paga de nuevo."))
        #expect(model.payTitle == "Pagar $300")

        await model.payAgain()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [50000, 30000], "El segundo intento manda lo que se debe")
    }

    @Test func whenNothingIsOwedAnymoreItConfirmsWithoutCharging() async throws {
        // El precio bajó por debajo de lo pagado: la API contesta que se debe 0. No hay «Pagar $0»: se confirma, y la API
        // lo confirma sin cobrar.
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled, .canceled]))
        await model.confirm()

        await repository.enqueuePay(.priceChanged(newTotal: 40000, newBalanceDue: 0))
        await model.payAgain()

        #expect(model.checkoutState == .notPaid(message: "El precio cambió: ya no falta nada por pagar. Toca «Confirmar registro» para terminar; no se cobra nada."))
        #expect(model.payTitle == "Confirmar registro")
        await model.payAgain()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [50000, 0])
    }

    @Test func withoutWhatIsOwedTheRegistrationIsReadAgain() async throws {
        // Una API anterior no manda `newBalanceDue`: se lee otra vez el registro y es el total nuevo menos lo pagado de
        // ahora ($200 en la puerta), no lo pagado que se tenía.
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled, .canceled]))
        await model.confirm()
        let hold = try #require(model.hold)
        await repository.put(hold.replacing(amountPaid: 20000, balanceDue: 30000))

        await repository.enqueuePay(.priceChanged(newTotal: 60000, newBalanceDue: nil))
        await model.payAgain()

        #expect(model.checkoutState == .notPaid(message: "El precio cambió: ahora falta pagar $400. Revisa y paga de nuevo."))
        await model.payAgain()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [50000, 40000])
    }

    @Test func aPayAnswerFromAnotherSessionIsNotShown() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let gated = GatedRegistrations(repository, pays: true)
        let sheet = PreviewCardSheet(results: [.canceled, .canceled])
        let model = flow(repository, sheet: sheet, registrations: gated)
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()
        #expect(model.canPayAgain)

        let paying = Task { await model.payAgain() }
        await gated.pays?.requested()
        session.switchAccount()
        await gated.pays?.answer(())
        await paying.value

        #expect(sheet.presented.count == 1, "La respuesta llegó con otra sesión: no se abre la hoja")
        #expect(model.checkoutState == .paying, "Lo de la otra cuenta no cambia nada")
        #expect(changes.version == 1)
    }

    @Test func payNowIsNotOfferedToAnotherSession() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = await summary(repository, sheet: PreviewCardSheet(results: [.canceled]))
        await model.confirm()
        #expect(model.canPayAgain)

        session.switchAccount()

        #expect(!model.canPayAgain)
        await model.payAgain()
        await model.cancelHold()
        #expect(await repository.payRequests.isEmpty)
        #expect(await repository.cancelRequests.isEmpty)
    }

    @Test func cancellingWhilePayingDoesNothing() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let sheet = HeldSheet()
        let model = await summary(repository, sheet: sheet)

        let confirming = Task { await model.confirm() }
        await sheet.results.requested()
        await model.cancelHold()
        #expect(await repository.cancelRequests.isEmpty, "Con la hoja abierta no se cancela el apartado")
        await sheet.results.answer(.canceled)
        await confirming.value

        await model.cancelHold()
        #expect(await repository.cancelRequests.map(\.id) == ["r_new_1"])
    }

    @Test func aFailedSheetIsCheckedNotConfirmed() async {
        let log = CheckoutLog()
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = flow(repository, sheet: PreviewCardSheet(results: [.failed(message: "Se perdió la conexión"), .completed]),
                         sleep: { _ in await log.record() })
        log.model = model
        await model.loadFamily()
        await model.continueFromPeople()

        // La hoja falla: mientras se le pregunta a la API, «Revisando tu pago…», no «Confirmando».
        await model.confirm()
        #expect(log.states == [.checking, .checking])
        #expect(log.idle == [false, false], "Mientras se revisa no se cierra ni se paga otra vez")
        #expect(model.checkoutState == .notPaid(message: "Se perdió la conexión."))

        // La hoja termina el pago: «Confirmando tu pago…», como antes.
        log.states = []
        await model.payAgain()
        #expect(log.states == [.confirming, .confirming, .confirming])
        #expect(model.checkoutState == .processing)
    }

    @Test func aCancelledConfirmationDoesNotGetStuck() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = flow(repository, sheet: PreviewCardSheet(results: [.completed]), sleep: { _ in throw CancellationError() })
        await model.loadFamily()
        await model.continueFromPeople()

        await model.confirm()

        #expect(model.checkoutState == .processing, "Dejar de esperar no es otra sesión: la hoja terminó, se está confirmando")
        #expect(changes.version == 2)
    }

    @Test func aPaymentAnsweredInAnotherSessionIsNotShown() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        await repository.confirmPayment("r_new_1", afterReads: 1)
        let sheet = HeldSheet()
        let model = await summary(repository, sheet: sheet)

        let confirming = Task { await model.confirm() }
        await sheet.results.requested()
        session.switchAccount()
        await sheet.results.answer(.completed)
        await confirming.value

        #expect(model.step == .payment)
        #expect(model.checkoutState == .paying, "Lo de la otra cuenta no cambia nada")
        #expect(model.result == nil)
        #expect(changes.version == 1)
    }
}

@MainActor
@Suite("Pago con tarjeta: pagar lo que falta desde mi registro")
struct PayFromDetailTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let keys = Keys()

    private func detail(
        _ repository: any MyRegistrationsRepository,
        id: MyRegistration.ID = "r_2",
        sheet: any CardPaymentSheet = PreviewCardSheet(),
        submitted: SubmittedCardPayments = SubmittedCardPayments(),
        now: @escaping @Sendable () -> Date = { Sample.now }
    ) -> RegistrationDetailViewModel {
        RegistrationDetailViewModel(
            id: id,
            repository: repository,
            session: session,
            changes: changes,
            checkout: CardCheckout(
                registrations: repository,
                sheet: sheet,
                session: session,
                submitted: submitted,
                timing: CardCheckout.Timing(pollInterval: .seconds(1), confirmationAttempts: 3, secretAttempts: 2, failureChecks: 2),
                sleep: { _ in },
                now: now
            ),
            makeKey: keys.make,
            sleep: { _ in },
            now: now
        )
    }

    /// Un apartado de tarjeta de $250 para Ana (`r_new_1`), hasta las 10:15.
    private func cardHold(_ repository: FakeRegistrationRepository) async {
        _ = try? await repository.register(
            RegistrationRequest(quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1"]), expectedTotal: 25000, payment: .card),
            idempotencyKey: UUID()
        )
    }

    @Test func aHoldWithABalancePaysItByCard() async throws {
        let repository = FakeRegistrationRepository()
        let sheet = PreviewCardSheet(results: [.completed])
        let model = detail(repository, sheet: sheet)
        await model.load()
        #expect(model.payTitle(at: Sample.now) == "Pagar $250 con tarjeta")

        await repository.confirmPayment("r_2", afterReads: 1)
        await model.payByCard()

        #expect(await repository.payRequests.map(\.request) == [PayRequest(registrationId: "r_2", expectedBalanceDue: 25000)])
        #expect(await repository.payRequests.map(\.key) == [Keys.key(1)])
        #expect(sheet.presented == ["pi_r_2_1_secret"])
        #expect(model.dialog == .notice(title: "¡Listo!", message: "Tu registro está confirmado."))
        #expect(model.state.value?.badge?.text == "Confirmado")
        #expect(model.payTitle(at: Sample.now) == nil)
        #expect(changes.version == 1)
    }

    @Test func noPayButtonWhenItCannotBePaidHere() async throws {
        // Confirmado.
        let confirmed = detail(FakeRegistrationRepository(), id: "r_1")
        await confirmed.load()
        #expect(confirmed.payTitle(at: Sample.now) == nil)

        // Sin llave publicable.
        let noKey = detail(FakeRegistrationRepository(), sheet: PreviewCardSheet(isAvailable: false))
        await noKey.load()
        #expect(noKey.payTitle(at: Sample.now) == nil)

        // Las reglas del evento no aceptan tarjeta.
        let repository = FakeRegistrationRepository()
        let pending = try await repository.registration(id: "r_2")
        await repository.put(pending.replacing(terms: RegistrationDetails.Terms(
            cancelByAttendee: true, cancellationSteps: [], paymentMethods: [.cash], payLaterEnabled: true,
            payBy: nil, depositRefundable: true, keepsPrice: true
        )))
        let cashOnly = detail(repository)
        await cashOnly.load()
        #expect(cashOnly.payTitle(at: Sample.now) == nil)
    }

    @Test func thePayButtonFollowsTheClock() async {
        // Un apartado de tarjeta: hasta que vence.
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        await cardHold(repository)
        let clock = TestClock()
        let hold = detail(repository, id: "r_new_1", now: { clock.now })
        await hold.load()
        #expect(hold.payTitle(at: Sample.now.addingTimeInterval(14 * 60 + 59)) == "Pagar $250 con tarjeta")
        #expect(hold.payTitle(at: Sample.now.addingTimeInterval(15 * 60)) == nil, "Venció el apartado: el botón se va")
        clock.advance(minutes: 15)
        await hold.payByCard()
        #expect(await repository.payRequests.isEmpty, "Tocar justo al vencer no cobra")

        // Un apartado para pagar en la iglesia, hasta su plazo.
        let atChurch = detail(FakeRegistrationRepository())
        await atChurch.load()
        let payBy = Sample.date("2026-12-16T06:00:00Z")
        #expect(atChurch.payTitle(at: payBy.addingTimeInterval(-1)) == "Pagar $250 con tarjeta")
        #expect(atChurch.payTitle(at: payBy) == nil, "Venció el plazo: el botón se va")
    }

    @Test func aChangedPriceKeepsWhatWasPaid() async throws {
        let repository = FakeRegistrationRepository()
        let pending = try await repository.registration(id: "r_2")
        // Ya se habían pagado $100 de los $250.
        await repository.put(pending.replacing(amountPaid: 10000, balanceDue: 15000))
        let model = detail(repository)
        await model.load()
        #expect(model.payTitle(at: Sample.now) == "Pagar $150 con tarjeta")

        await repository.enqueuePay(.priceChanged(newTotal: 30000, newBalanceDue: 20000))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "El precio cambió", message: "Ahora falta pagar $200. Revisa y paga de nuevo."))
        #expect(model.payTitle(at: Sample.now) == "Pagar $200 con tarjeta", "Lo que la API dice que se debe")

        await model.payByCard()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [15000, 20000])
    }

    @Test func aPaymentAtTheDoorMeanwhileShowsWhatIsReallyOwed() async throws {
        let repository = FakeRegistrationRepository()
        let pending = try await repository.registration(id: "r_2")
        let model = detail(repository)
        await model.load()
        #expect(model.payTitle(at: Sample.now) == "Pagar $250 con tarjeta")
        // Mientras se veía el registro, alguien pagó $100 en la puerta.
        await repository.put(pending.replacing(amountPaid: 10000, balanceDue: 15000))

        await repository.enqueuePay(.priceChanged(newTotal: 25000, newBalanceDue: 15000))
        await model.payByCard()

        #expect(model.dialog == .notice(title: "Lo que debes cambió", message: "Ahora falta pagar $150. Revisa y paga de nuevo."))
        #expect(model.state.value?.details.amountPaid == 10000, "Se volvió a leer el registro: lo pagado de ahora")
        #expect(model.payTitle(at: Sample.now) == "Pagar $150 con tarjeta")
        await model.payByCard()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [25000, 15000], "No vuelve a pedir $250")
    }

    @Test func whenNothingIsOwedAnymoreTheDetailConfirmsWithoutCharging() async throws {
        let repository = FakeRegistrationRepository()
        let model = detail(repository)
        await model.load()

        await repository.enqueuePay(.priceChanged(newTotal: 30000, newBalanceDue: 0))
        await model.payByCard()

        #expect(model.dialog == .notice(
            title: "El precio cambió",
            message: "Ya no falta nada por pagar. Toca «Confirmar registro» para terminar; no se cobra nada."
        ))
        #expect(model.payTitle(at: Sample.now) == "Confirmar registro", "No «Pagar $0 con tarjeta»")
        await model.payByCard()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [25000, 0])
    }

    @Test func whatWasOwedDoesNotOutliveAReload() async throws {
        let repository = FakeRegistrationRepository()
        let pending = try await repository.registration(id: "r_2")
        let model = detail(repository)
        await model.load()
        await repository.enqueuePay(.priceChanged(newTotal: 30000, newBalanceDue: 20000))
        await model.payByCard()
        #expect(model.payTitle(at: Sample.now) == "Pagar $200 con tarjeta")

        // Otro pago en la puerta y el registro vuelve a cargar: se manda lo leído, no lo que dijo la API antes.
        await repository.put(pending.replacing(amountPaid: 10000, balanceDue: 15000))
        await model.load()

        #expect(model.payTitle(at: Sample.now) == "Pagar $150 con tarjeta")
        await model.payByCard()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [25000, 15000])
    }

    @Test func withoutWhatIsOwedItComesFromTheRegistrationReadAgain() async throws {
        let repository = FakeRegistrationRepository()
        let pending = try await repository.registration(id: "r_2")
        let model = detail(repository)
        await model.load()
        await repository.put(pending.replacing(amountPaid: 10000, balanceDue: 15000))

        // Una API anterior: sin `newBalanceDue`. El total nuevo menos lo pagado de ahora ($100), no lo que se tenía ($0).
        await repository.enqueuePay(.priceChanged(newTotal: 30000, newBalanceDue: nil))
        await model.payByCard()

        #expect(model.dialog == .notice(title: "El precio cambió", message: "Ahora falta pagar $200. Revisa y paga de nuevo."))
        await model.payByCard()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [25000, 20000])
    }

    @Test func aPayAnswerFromAnotherSessionIsNotShown() async {
        let repository = FakeRegistrationRepository()
        let gated = GatedRegistrations(repository, pays: true)
        let sheet = PreviewCardSheet(results: [.completed])
        let model = detail(gated, sheet: sheet)
        await model.load()

        let paying = Task { await model.payByCard() }
        await gated.pays?.requested()
        session.switchAccount()
        await gated.pays?.answer(())
        await paying.value

        #expect(sheet.presented.isEmpty, "La respuesta llegó con otra sesión: no se abre la hoja")
        #expect(model.dialog == nil)
        #expect(changes.version == 0)
    }

    @Test func aRepeatedPayAnswerShowsTheRegistrationAsItIsNow() async throws {
        let base = try await FakeRegistrationRepository().registration(id: "r_2")
        let cases: [(RegistrationDetails, RegistrationDetailViewModel.Dialog?)] = [
            (base.replacing(status: .confirmed, amountPaid: 25000, balanceDue: 0),
             .notice(title: "¡Listo!", message: "Tu registro está confirmado.")),
            (base.replacing(status: .expired, balanceDue: 0),
             .notice(title: "Venció el apartado", message: "Los lugares quedaron libres. Puedes registrarte de nuevo.")),
            (base.replacing(status: .cancelled, balanceDue: 0),
             .notice(title: "Se canceló el registro", message: "Los lugares quedaron libres.")),
            (base.replacing(status: .waitlisted), nil),
        ]
        for (answer, dialog) in cases {
            let repository = FakeRegistrationRepository()
            let sheet = PreviewCardSheet()
            let model = detail(repository, sheet: sheet)
            await model.load()
            await repository.enqueuePay(.registration(answer))

            await model.payByCard()

            #expect(model.dialog == dialog, "\(answer.status)")
            #expect(model.state.value?.registration.status == answer.status)
            #expect(sheet.presented.isEmpty, "\(answer.status): no se abre la hoja")
        }
    }

    @Test func aRegistrationThatStopsBeingAHoldWhilePayingIsShownAsItIs() async throws {
        let repository = FakeRegistrationRepository()
        let pending = try await repository.registration(id: "r_2")
        // `payRegistration` contesta el pago sin `clientSecret` todavía; mientras se espera, la API ya lo muestra
        // en lista de espera.
        let open = pending.replacing(paymentMethod: .card, payment: payment("pay_r_2", .pending, amount: 25000))
        let sheet = PreviewCardSheet()
        let model = detail(repository, sheet: sheet)
        await model.load()
        #expect(model.payTitle(at: Sample.now) != nil)
        await repository.enqueuePay(.registration(open))
        await repository.replace(pending.replacing(status: .waitlisted), afterReads: 1)

        await model.payByCard()

        #expect(await repository.payRequests.count == 1)

        #expect(model.state.value?.registration.status == .waitlisted, "Se muestra como está ahora")
        #expect(model.dialog == nil)
        #expect(sheet.presented.isEmpty)
    }

    @Test func theScreenReloadsOnlyWhileConfirming() async {
        let repository = FakeRegistrationRepository()
        let model = detail(repository)
        await model.load()

        await model.watchConfirmation(attempts: 3)

        #expect(await repository.detailRequests.count == 1, "Sin un pago confirmándose no se recarga")
    }

    @Test func everyAnswerOfPayHasItsText() async {
        let repository = FakeRegistrationRepository()
        let model = detail(repository)
        await model.load()

        await repository.enqueuePay(.paymentFailed(declineCode: "generic_decline", message: "Stripe no aceptó el cobro"))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "No pudimos cobrar", message: "Stripe no aceptó el cobro."))

        await repository.enqueuePay(.paymentMethodNotAllowed)
        await model.payByCard()
        #expect(model.dialog == .notice(
            title: "No se puede pagar con tarjeta",
            message: "Este registro ya no acepta pago con tarjeta. Paga en la iglesia."
        ))

        await repository.enqueuePay(.priceChanged(newTotal: 30000, newBalanceDue: 30000))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "El precio cambió", message: "Ahora falta pagar $300. Revisa y paga de nuevo."))
        #expect(model.payTitle(at: Sample.now) == "Pagar $300 con tarjeta", "Se confirma con el saldo nuevo")

        await repository.setFailure(AppError(.offline))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "No pudimos abrir el pago", message: AppError(.offline).message))

        // Ya no se paga: lo que dice la API (venció, o se canceló la función o el evento), y no se vuelve a ofrecer.
        await repository.setFailure(nil)
        await repository.enqueuePay(.holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "Ya no se puede pagar", message: "Venció el apartado. Empieza el registro de nuevo."))
        #expect(changes.version == 1)
        #expect(model.payTitle(at: Sample.now) == nil, "No se ofrece pagar otra vez")

        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [25000, 25000, 25000, 30000, 30000])
    }

    @Test func theKeyOfPayIsRepeatedSpentAndChanged() async {
        let repository = FakeRegistrationRepository()
        let model = detail(repository, sheet: PreviewCardSheet(results: []))
        await model.load()

        await repository.setFailure(AppError(.offline))
        await model.payByCard()
        await model.payByCard()
        await repository.setFailure(nil)
        await model.payByCard()   // contesta el registro: la llave se gasta (y la hoja se cierra sin pagar)
        await model.payByCard()
        await repository.enqueuePay(.priceChanged(newTotal: 30000, newBalanceDue: 30000))
        await model.payByCard()
        await model.payByCard()   // otro saldo, otra llave

        #expect(await repository.payRequests.map(\.key) == [
            Keys.key(1), Keys.key(1), Keys.key(1), Keys.key(2), Keys.key(3), Keys.key(4),
        ])
    }

    @Test func aPaymentBeingConfirmedIsNotOfferedAgain() async {
        let repository = FakeRegistrationRepository()
        let submitted = SubmittedCardPayments()
        let model = detail(repository, sheet: PreviewCardSheet(results: [.completed]), submitted: submitted)
        await model.load()

        await model.payByCard()

        #expect(model.isConfirmingPayment)
        #expect(model.payTitle(at: Sample.now) == nil, "Nunca se ofrece pagar otra vez mientras la API confirma")
        #expect(changes.version == 1)

        // La pantalla se actualiza sola hasta que el cobro entra, y ahí deja de recargar.
        let reads = await repository.detailRequests.count
        await repository.confirmPayment("r_2", afterReads: 2)
        await model.watchConfirmation(attempts: 5)
        #expect(model.state.value?.badge?.text == "Confirmado")
        #expect(!model.isConfirmingPayment)
        #expect(await repository.detailRequests.count == reads + 2)
    }

    @Test func tappingPayTwiceOpensOneSheet() async {
        let repository = FakeRegistrationRepository()
        let sheet = HeldSheet()
        let model = detail(repository, sheet: sheet)
        await model.load()

        let first = Task { await model.payByCard() }
        let second = Task { await model.payByCard() }
        await sheet.results.requested()
        await sheet.results.answer(.canceled)
        await first.value
        await second.value

        #expect(await repository.payRequests.count == 1)
        #expect(sheet.presented.count == 1)
    }

    @Test func aPaymentFinishedInAnotherSessionIsNotShown() async {
        let repository = FakeRegistrationRepository()
        await repository.confirmPayment("r_2", afterReads: 1)
        let sheet = HeldSheet()
        let model = detail(repository, sheet: sheet)
        await model.load()

        let paying = Task { await model.payByCard() }
        await sheet.results.requested()
        session.switchAccount()
        await sheet.results.answer(.completed)
        await paying.value

        #expect(model.dialog == nil)
        #expect(changes.version == 0)
    }

    @Test func theHoldClockOfACardHold() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        _ = try? await repository.register(
            RegistrationRequest(quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1"]), expectedTotal: 25000, payment: .card),
            idempotencyKey: UUID()
        )
        let model = detail(repository, id: "r_new_1")
        await model.load()
        let content = model.state.value

        #expect(content?.holdText(at: Sample.now) == "Termina tu pago: quedan 15 min (hasta las 10:15 a.m.).")
        #expect(content?.holdText(at: Sample.now.addingTimeInterval(16 * 60)) == "Venció el apartado: los lugares quedan libres.")
        #expect(model.payTitle(at: Sample.now) == "Pagar $250 con tarjeta")
    }
}
