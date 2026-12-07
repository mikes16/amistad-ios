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

@MainActor
@Suite("Pago con tarjeta: el cobro y la confirmación")
struct CardCheckoutTests {
    private let session = FixedSession(isSignedIn: true)
    private let clock = TestClock()
    private let waits = Waits()
    private let submitted = SubmittedCardPayments()

    private func checkout(_ repository: FakeRegistrationRepository, sheet: any CardPaymentSheet) -> CardCheckout {
        let waits = waits
        let clock = clock
        return CardCheckout(
            registrations: repository,
            sheet: sheet,
            session: session,
            submitted: submitted,
            timing: CardCheckout.Timing(pollInterval: .seconds(1), confirmationAttempts: 4, secretAttempts: 3),
            sleep: { _ in await waits.wait() },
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

        let failed = await checkout(repository, sheet: PreviewCardSheet(results: [.failed(message: "Tarjeta vencida")])).pay(registration)
        #expect(failed == .notPaid(registration, .failed("Tarjeta vencida")))
        #expect(await repository.detailRequests.isEmpty, "Sin terminar la hoja no se pregunta")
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

    private func flow(_ repository: FakeRegistrationRepository, sheet: any CardPaymentSheet) -> RegistrationFlowViewModel {
        let clock = clock
        return RegistrationFlowViewModel(
            event: .retreat,
            repository: repository,
            registrations: repository,
            session: session,
            changes: changes,
            checkout: CardCheckout(
                registrations: repository,
                sheet: sheet,
                session: session,
                submitted: SubmittedCardPayments(),
                timing: CardCheckout.Timing(pollInterval: .seconds(1), confirmationAttempts: 3, secretAttempts: 2),
                sleep: { _ in },
                now: { clock.now }
            ),
            makeKey: keys.make,
            now: { clock.now }
        )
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
        guard case .expired(let message) = model.checkoutState else {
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

        await repository.enqueuePay(.priceChanged(newTotal: 60000))
        await model.payAgain()
        #expect(model.checkoutState == .notPaid(message: "El precio cambió: ahora falta pagar $600. Revisa y paga de nuevo."))

        // Confirma otra vez con el saldo nuevo.
        await model.payAgain()
        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [50000, 50000, 50000, 60000])

        await repository.enqueuePay(.holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        await model.payAgain()
        #expect(model.checkoutState == .expired(message: "Venció el apartado. Empieza el registro de nuevo."))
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
        _ repository: FakeRegistrationRepository,
        id: MyRegistration.ID = "r_2",
        sheet: any CardPaymentSheet = PreviewCardSheet(),
        submitted: SubmittedCardPayments = SubmittedCardPayments()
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
                timing: CardCheckout.Timing(pollInterval: .seconds(1), confirmationAttempts: 3, secretAttempts: 2),
                sleep: { _ in },
                now: { Sample.now }
            ),
            makeKey: keys.make,
            sleep: { _ in },
            now: { Sample.now }
        )
    }

    @Test func aHoldWithABalancePaysItByCard() async throws {
        let repository = FakeRegistrationRepository()
        let sheet = PreviewCardSheet(results: [.completed])
        let model = detail(repository, sheet: sheet)
        await model.load()
        #expect(model.payTitle == "Pagar $250 con tarjeta")

        await repository.confirmPayment("r_2", afterReads: 1)
        await model.payByCard()

        #expect(await repository.payRequests.map(\.request) == [PayRequest(registrationId: "r_2", expectedBalanceDue: 25000)])
        #expect(await repository.payRequests.map(\.key) == [Keys.key(1)])
        #expect(sheet.presented == ["pi_r_2_1_secret"])
        #expect(model.dialog == .notice(title: "¡Listo!", message: "Tu registro está confirmado."))
        #expect(model.state.value?.badge?.text == "Confirmado")
        #expect(model.payTitle == nil)
        #expect(changes.version == 1)
    }

    @Test func noPayButtonWhenItCannotBePaidHere() async {
        // Confirmado.
        let confirmed = detail(FakeRegistrationRepository(), id: "r_1")
        await confirmed.load()
        #expect(confirmed.payTitle == nil)

        // Sin llave publicable.
        let noKey = detail(FakeRegistrationRepository(), sheet: PreviewCardSheet(isAvailable: false))
        await noKey.load()
        #expect(noKey.payTitle == nil)
    }

    @Test func everyAnswerOfPayHasItsText() async {
        let repository = FakeRegistrationRepository()
        let model = detail(repository)
        await model.load()

        await repository.enqueuePay(.holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "Venció el apartado", message: "Venció el apartado. Empieza el registro de nuevo."))
        #expect(changes.version == 1)

        await repository.enqueuePay(.paymentFailed(declineCode: "generic_decline", message: "Stripe no aceptó el cobro"))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "No pudimos cobrar", message: "Stripe no aceptó el cobro."))

        await repository.enqueuePay(.paymentMethodNotAllowed)
        await model.payByCard()
        #expect(model.dialog == .notice(
            title: "No se puede pagar con tarjeta",
            message: "Este registro ya no acepta pago con tarjeta. Paga en la iglesia."
        ))

        await repository.enqueuePay(.priceChanged(newTotal: 30000))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "El precio cambió", message: "Ahora falta pagar $300. Revisa y paga de nuevo."))
        #expect(model.payTitle == "Pagar $300 con tarjeta", "Se confirma con el saldo nuevo")

        await repository.setFailure(AppError(.offline))
        await model.payByCard()
        #expect(model.dialog == .notice(title: "No pudimos abrir el pago", message: AppError(.offline).message))

        #expect(await repository.payRequests.map(\.request.expectedBalanceDue) == [25000, 25000, 25000, 25000, 30000])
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
        await repository.enqueuePay(.priceChanged(newTotal: 30000))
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
        #expect(model.payTitle == nil, "Nunca se ofrece pagar otra vez mientras la API confirma")
        #expect(changes.version == 1)

        // La pantalla se actualiza sola hasta que el cobro entra.
        await repository.confirmPayment("r_2", afterReads: 2)
        await model.watchConfirmation(attempts: 5)
        #expect(model.state.value?.badge?.text == "Confirmado")
        #expect(!model.isConfirmingPayment)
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
        #expect(model.payTitle == "Pagar $250 con tarjeta")
    }
}
