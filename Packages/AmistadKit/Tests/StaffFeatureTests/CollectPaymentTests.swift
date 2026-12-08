import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Lo que contestaría la API a un pago: cómo quedó el registro.
func recordedOutcome(_ registrationId: String = "r_2", total: Int = 50000, paid: Int, method: PaymentMethod = .cash) -> PaymentOutcome {
    let left = total - paid
    return .recorded(PaymentRecorded(
        registrationId: registrationId, status: left == 0 ? .confirmed : .pendingPayment, totalCents: total,
        amountPaidCents: paid, balanceDueCents: left,
        payment: DoorPayment(id: "pay_1", method: method, amountCents: paid, reference: nil, createdAt: doorNow)
    ))
}

@MainActor
@Suite("Servidores: cobrar lo que falta")
struct CollectPaymentTests {
    let session = FakeStaffSession()
    let pending = registration("r_2", "Laura Méndez", status: .pendingPayment, payment: .pending, due: 25000, sessionId: "se_6")
    let lists: MemoryRosterStore
    let online = Online()
    let keys = KeyMaker()
    let me: ProfileBox
    let repository = GatedBoxOffice(FakeStaffRepository())

    init() {
        lists = MemoryRosterStore([doorRoster([doorRegistration("r_1"), pending])])
        me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.boxOffice, sessionId: "se_6")])]))
    }

    func model(_ registration: RosterRegistration? = nil) -> CollectPaymentViewModel {
        let me = me
        let online = online
        let keys = keys
        return CollectPaymentViewModel(
            eventId: "ev_1",
            registration: registration ?? pending,
            repository: repository,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()),
            session: session,
            profile: { me.value },
            isOnline: { online.value },
            now: { doorNow },
            makeKey: { keys.next() }
        )
    }

    /// Paga y suelta la respuesta.
    func pay(_ model: CollectPaymentViewModel, answer: PaymentOutcome) async {
        let paying = Task { await model.pay() }
        await repository.payments.requested()
        await repository.payments.answer(answer)
        await paying.value
    }

    @Test func byDefaultTheWholeBalanceAndTheListIsUpdatedWithTheAnswer() async throws {
        let model = model()
        #expect(model.amountText == "250")
        #expect(model.chargeTitle == "Cobrar $250")
        await pay(model, answer: recordedOutcome(total: 50000, paid: 50000))
        let charge = try #require(await repository.log.charges.first)
        #expect(charge.amountCents == 25000)
        #expect(charge.payment == DoorPaymentInput(method: .cash, reference: nil))
        #expect(model.isPaid)
        #expect(model.summary == "Pagado. Total $500 · pagado $500.")
        let list = try #require(await lists.load(eventId: "ev_1"))
        let saved = try #require(list.registrations.first { $0.id == "r_2" })
        #expect(saved.status == .confirmed)
        #expect(saved.paymentState == .paid)
        #expect(saved.amountDueCents == 0)
    }

    @Test func aPartialPaymentTheAPIAccepts() async throws {
        let model = model()
        model.partial = true
        model.amountText = "100.50"
        #expect(model.chargeTitle == "Cobrar $100.50")
        await pay(model, answer: recordedOutcome(total: 50000, paid: 35050))
        #expect(await repository.log.charges.first?.amountCents == 10050)
        #expect(!model.isPaid)
        #expect(model.summary == "Quedan $149.50 por pagar. Total $500 · pagado $350.50.")
        let saved = try #require(await lists.load(eventId: "ev_1")).registrations.first { $0.id == "r_2" }
        #expect(saved?.amountDueCents == 14950)
        #expect(saved?.paymentState == .pending)
    }

    @Test func twoEqualPaymentsInARowCarryTwoKeys() async throws {
        // Paga $100 hoy y otros $100 en otra visita (con el registro abierto): son dos pagos, no la misma respuesta.
        let first = model()
        first.partial = true
        first.amountText = "100"
        await pay(first, answer: recordedOutcome(total: 50000, paid: 35000))
        let second = model()
        second.partial = true
        second.amountText = "100"
        await pay(second, answer: recordedOutcome(total: 50000, paid: 45000))
        let charges = await repository.log.charges
        #expect(charges.map(\.amountCents) == [10000, 10000])
        #expect(charges[0].key != charges[1].key)
    }

    @Test func aPartialPaymentTheAPIDoesNotAcceptIsExplainedAndNoLongerOffered() async {
        let model = model()
        model.partial = true
        model.amountText = "100"
        await pay(model, answer: .refused(PaymentRefusal(reason: .partialNotAllowed, balanceDueCents: 25000, message: "x")))
        #expect(model.problem == "Este registro se paga completo: no tiene una fecha límite de pago por delante, así que no acepta pagos parciales.")
        #expect(!model.offersPartial)
        #expect(!model.partial)
        #expect(model.amountCents == 25000, "Ahora se cobra todo")
        #expect(!model.cannotPay)
    }

    @Test(arguments: [
        (PaymentRefusal.Reason.notPayable, "Este registro ya no recibe pagos: está cancelado o cerrado.", true),
        (.nothingDue, "Este registro ya está pagado.", true),
        (.noRoom, "Este registro venció y ya no hay lugar para reactivarlo.", true),
        (.amountTooLarge, "El monto pasa de lo que falta por pagar ($200).", false),
    ])
    func eachReasonAPaymentIsNotAccepted(reason: PaymentRefusal.Reason, text: String, final: Bool) async {
        let model = model()
        await pay(model, answer: .refused(PaymentRefusal(reason: reason, balanceDueCents: 20000, message: "x")))
        #expect(model.problem == text)
        #expect(model.cannotPay == final)
        if reason == .amountTooLarge {
            #expect(model.balanceDueCents == 20000, "Lo que falta, según la API")
            #expect(model.amountText == "200")
        }
        if final {
            await model.pay()
            #expect(await repository.log.charges.count == 1, "Ya no se le puede cobrar: no se manda otro")
        }
    }

    @Test(arguments: [("abc", "Escribe un monto válido, como 250 o 250.50."), ("0", "El monto debe ser mayor a cero."), ("300", "No puede pasar de lo que falta ($250).")])
    func anAmountThatIsNotRightIsNotSent(text: String, problem: String) async {
        let model = model()
        model.partial = true
        model.amountText = text
        await model.pay()
        #expect(model.fieldErrors["amount"] == problem)
        #expect(await repository.log.charges.isEmpty)
    }

    @Test func aTerminalNeedsItsFolioAndARepeatedOneIsSaidNextToIt() async {
        let model = model()
        model.method = .terminal
        await model.pay()
        #expect(model.fieldErrors["reference"] == "Escribe el folio de la terminal.")
        model.reference = "T-77"
        let paying = Task { await model.pay() }
        await repository.payments.requested()
        await repository.payments.fail(StaffRejected(message: "Ese folio ya se registró en otro pago.", fields: ["input.reference": "Ese folio ya se registró en otro pago."]))
        await paying.value
        #expect(model.fieldErrors == ["reference": "Ese folio ya se registró en otro pago."])
        #expect(!model.unknownOutcome)
        #expect(await repository.log.charges.first?.payment == DoorPaymentInput(method: .terminal, reference: "T-77"))
    }

    @Test func withoutAnswerItIsReviewedWithTheSameKeyAndADoubleTapSendsOne() async throws {
        let model = model()
        let first = Task { await model.pay() }
        await repository.payments.requested()
        await model.pay()
        await repository.payments.fail(AppError(.sessionUnverified))
        await first.value
        #expect(model.unknownOutcome)
        #expect(!model.canEdit)
        await model.pay()
        #expect(await repository.log.charges.count == 1)
        let review = Task { await model.review() }
        await repository.payments.requested()
        await repository.payments.answer(recordedOutcome(total: 25000, paid: 25000))
        await review.value
        let charges = await repository.log.charges
        #expect(charges.count == 2)
        #expect(charges[1] == charges[0], "Igual y con la misma llave")
        #expect(model.isPaid)
    }

    @Test func withoutSignalNothingIsSent() async {
        online.value = false
        let model = model()
        await model.pay()
        #expect(model.problem == BoxOfficeText.offline)
        #expect(await repository.log.charges.isEmpty)
    }

    @Test func onlyWithABoxOfficeThatReachesTheRegistration() {
        // Mi Taquilla es de otra función.
        me.value = profile([staffEvent("ev_1", grants: [grant(.boxOffice, sessionId: "se_8")])])
        #expect(!model().hasPermission)
        #expect(model().closedNotice == BoxOfficeText.noPermission)
        // Un registro a todo el evento lo alcanza cualquier Taquilla.
        let wholeEvent = registration("r_3", status: .pendingPayment, payment: .pending, due: 100, sessionId: nil)
        #expect(model(wholeEvent).hasPermission)
        // Un permiso del día de la función también.
        me.value = profile([staffEvent("ev_1", grants: [grant(.boxOffice, dayId: "d_12")])])
        let byDay = CollectPaymentViewModel(
            eventId: "ev_1", registration: pending, sessionDayId: "d_12", repository: repository,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()), session: session,
            profile: { [me] in me.value }, isOnline: { true }, now: { doorNow }
        )
        #expect(byDay.hasPermission)
    }

    @Test func anAnswerThatArrivesWithAnotherSessionIsNotShownNorTouchesTheList() async throws {
        let model = model()
        let paying = Task { await model.pay() }
        await repository.payments.requested()
        session.switchAccount()
        await repository.payments.answer(recordedOutcome(total: 25000, paid: 25000))
        await paying.value
        #expect(model.recorded == nil)
        #expect(try #require(await lists.load(eventId: "ev_1")).registrations.first { $0.id == "r_2" }?.paymentState == .pending)
    }
}
