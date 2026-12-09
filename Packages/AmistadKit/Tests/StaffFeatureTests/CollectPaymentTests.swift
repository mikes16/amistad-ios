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
    let chargeStore = MemoryPendingChargeStore()
    let charges: PendingCharges

    init() {
        lists = MemoryRosterStore([doorRoster([doorRegistration("r_1"), pending])])
        me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.boxOffice, sessionId: "se_6")])]))
        charges = PendingCharges(
            store: chargeStore, session: session, repository: repository,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()),
            now: { doorNow }, makeKey: { [keys] in keys.next() }
        )
    }

    func model(_ registration: RosterRegistration? = nil, sessionDayId: String? = nil) -> CollectPaymentViewModel {
        let me = me
        let online = online
        return CollectPaymentViewModel(
            eventId: "ev_1",
            registration: registration ?? pending,
            sessionDayId: sessionDayId,
            charges: charges,
            session: session,
            profile: { me.value },
            isOnline: { online.value },
            now: { doorNow }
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
        // Paga $100 hoy y otros $100 en otra visita (el registro abierto otra vez): son dos pagos, no la misma respuesta.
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
        #expect(charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(2)])
    }

    @Test func theSamePaymentAgainOnTheSameScreenAfterAnAnswerCarriesANewKey() async throws {
        // La API no lo aceptó por un motivo que no cierra el cobro: se puede mandar otra vez, igual, y es otro cobro.
        let model = model()
        model.partial = true
        model.amountText = "100"
        await pay(model, answer: .refused(PaymentRefusal(reason: .unknown, balanceDueCents: 25000, message: "Intenta en un momento.")))
        #expect(model.problem == "Intenta en un momento.")
        #expect(model.pending == nil)
        await pay(model, answer: recordedOutcome(total: 50000, paid: 35000))
        let charges = await repository.log.charges
        #expect(charges[0].amountCents == charges[1].amountCents)
        #expect(charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(2)])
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
        // Con saldo, `not_payable` no dice por qué (con saldo 0 es que se canceló: CancelledByChurchDoorTests).
        (PaymentRefusal.Reason.notPayable, "Este registro no recibe pagos.", true),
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
        #expect(model.pending == nil, "La API contestó: no cobró")
        #expect(await repository.log.charges.first?.payment == DoorPaymentInput(method: .terminal, reference: "T-77"))
    }

    @Test func withoutAnswerItIsReviewedWithTheSameKeyAndADoubleTapSendsOne() async throws {
        let model = model()
        let first = Task { await model.pay() }
        await repository.payments.requested()
        await model.pay()
        await repository.payments.fail(AppError(.sessionUnverified))
        await first.value
        guard case .unconfirmed(let pending) = model.pending else {
            Issue.record("Queda sin confirmar")
            return
        }
        #expect(pending.names == ["Laura Méndez"])
        #expect(!model.canEdit)
        #expect(model.canLeave, "Siempre hay salida: queda guardado")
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
        #expect(model.pending == nil)
    }

    @Test func leavingKeepsItAndNoOtherRegistrationIsChargedUntilItIsReviewed() async throws {
        let first = model()
        let paying = Task { await first.pay() }
        await repository.payments.requested()
        await repository.payments.fail(URLError(.networkConnectionLost))
        await paying.value
        // «Salir», y se abre otro registro del mismo evento.
        let other = registration("r_3", "Pedro Páramo", status: .pendingPayment, payment: .pending, due: 10000, sessionId: "se_6")
        let model = model(other)
        await model.open()
        guard case .unconfirmed(let pending) = model.pending, case .payment(let request, _) = pending.content else {
            Issue.record("Se ve el cobro sin confirmar")
            return
        }
        #expect(request.registrationId == "r_2")
        await model.pay()
        #expect(await repository.log.charges.count == 1, "No se cobra otro")
        let review = Task { await model.review() }
        await repository.payments.requested()
        await repository.payments.answer(recordedOutcome(total: 25000, paid: 25000))
        await review.value
        #expect(model.recorded == nil, "No era el de este registro")
        #expect(model.notice == "El cobro que estaba sin confirmar sí quedó registrado. Ya puedes cobrar aquí.")
        #expect(model.canEdit)
        #expect(try #require(await lists.load(eventId: "ev_1")).registrations.first { $0.id == "r_2" }?.paymentState == .paid)
        await pay(model, answer: recordedOutcome("r_3", total: 10000, paid: 10000))
        #expect(await repository.log.charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(1), KeyMaker.key(2)])
        #expect(model.isPaid)
    }

    @Test func aSaleResolvedHereShowsWhatWasSold() async throws {
        // Una venta de la taquilla quedó sin confirmar; se revisa desde el cobro de un registro.
        let box = BoxOfficeViewModel(
            eventId: "ev_1", repository: repository, charges: charges, session: session, profile: { [me] in me.value }, isOnline: { true },
            now: { doorNow }
        )
        me.value = profile([staffEvent("ev_1", grants: [grant(.boxOffice)])])
        box.people[0].name = "Karla Ibarra"
        await box.requestQuote()
        box.startCharge()
        let selling = Task { await box.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await selling.value

        let model = model()
        await model.open()
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome("r_door", total: 35000, people: ["Karla Ibarra"]))
        await review.value
        let sold = try #require(model.resolvedSale, "Lo vendido se ve aquí, con sus boletos")
        #expect(sold.tickets.map(\.code) == ["AMS1.k1.r_door_a0"])
        #expect(model.notice == "La venta que estaba sin confirmar sí quedó registrada. Ya puedes cobrar aquí.")
        #expect(model.recorded == nil)
        model.closeResolvedSale()
        #expect(model.resolvedSale == nil)
        #expect(model.canEdit, "Y sigue el cobro de este registro")
    }

    /// Lo que la API rechaza antes de correr el cobro: no se cobró, y así se dice.
    @Test(arguments: ["unknown_operation", "invalid_operation", "feature_disabled", "not_configured"])
    func aRejectionBeforeRunningSaysNothingWasCharged(code: String) async {
        let model = model()
        let paying = Task { await model.pay() }
        await repository.payments.requested()
        await repository.payments.fail(AppError(.failed, code: code))
        await paying.value
        #expect(model.pending == nil)
        #expect(model.problem?.hasSuffix("No se cobró nada.") == true, "\(model.problem ?? "")")
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") == .none, "Nada guardado: no bloquea el evento")
    }

    /// Un mensaje del panel sin punto no se pega con «No se cobró nada.».
    @Test func aPanelMessageWithoutItsPeriodIsStillASentence() {
        let error = AppError(.updateRequired, code: "update_required", serverMessage: "Actualiza Servidores")
        #expect(BoxOfficeText.notCharged(error) == "Actualiza Servidores. No se cobró nada.")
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
        #expect(model(sessionDayId: "d_12").hasPermission)
        #expect(!model().hasPermission, "Sin saber el día, no")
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
