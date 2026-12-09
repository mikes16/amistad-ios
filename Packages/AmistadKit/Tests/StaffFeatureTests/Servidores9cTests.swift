import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// El registro de r_2 con lo que la lista dice de su dinero desde el 9c.
private func withMoney(payBy: Date?, total: Int? = 50000) -> RosterRegistration {
    RosterRegistration(
        id: "r_2", status: .pendingPayment, sessionId: "se_6", contactName: "Laura Méndez", phoneLast4: nil, paymentState: .pending,
        amountDueCents: 25000, attendees: [RosterAttendee(id: "a_2", name: "Laura Méndez", isActive: true)], tickets: [], checkins: [],
        credentials: [], totalCents: total, paidCents: total.map { $0 - 25000 }, payBy: payBy
    )
}

@MainActor
@Suite("Servidores: cobrar con lo que el evento acepta en puerta")
struct CollectPayment9cTests {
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
            now: { doorNow }, makeKey: { [keys] in keys.next() }, sleep: { _ in }
        )
    }

    func model(_ registration: RosterRegistration? = nil, doorMethods: (@MainActor () async -> [PaymentMethod]?)? = nil) -> CollectPaymentViewModel {
        let me = me
        let online = online
        return CollectPaymentViewModel(
            eventId: "ev_1", registration: registration ?? pending, doorMethods: doorMethods, charges: charges, session: session,
            profile: { me.value }, isOnline: { online.value }, now: { doorNow }
        )
    }

    func pay(_ model: CollectPaymentViewModel, answer: PaymentOutcome) async {
        let paying = Task { await model.pay() }
        await repository.payments.requested()
        await repository.payments.answer(answer)
        await paying.value
    }

    /// Cobrado sin respuesta, y luego «Revisar»: el reenvío dice `not_found` y se pregunta por la llave.
    func reviewedAfterNotFound(_ model: CollectPaymentViewModel, lookups: [DoorCharge?]) async {
        let first = Task { await model.pay() }
        await repository.payments.requested()
        await repository.payments.fail(AppError(.offline))
        await first.value
        let review = Task { await model.review() }
        await repository.payments.requested()
        await repository.payments.fail(AppError(.failed, code: "not_found"))
        for lookup in lookups {
            await repository.lookups.requested()
            await repository.lookups.answer(lookup)
        }
        await review.value
    }

    @Test func onlyTheMethodsTheEventTakesAtTheDoorAreOffered() async {
        let terminalOnly = model(doorMethods: { [.terminal] })
        #expect(terminalOnly.methods == [.cash, .terminal], "Hasta saberlas, la API decide")
        await terminalOnly.open()
        #expect(terminalOnly.methods == [.terminal])
        #expect(terminalOnly.method == .terminal, "La que acepta, ya elegida")
        let withCard = model(doorMethods: { [.card, .cash] })
        await withCard.open()
        #expect(withCard.methods == [.cash], "Tarjeta no se cobra en puerta")
        let unknown = model(doorMethods: { nil })
        await unknown.open()
        #expect(unknown.methods == [.cash, .terminal], "No se pudieron saber: se ofrecen las dos")
        #expect(!unknown.noDoorMethods)
    }

    @Test func anEventThatTakesNothingAtTheDoorIsNotCharged() async {
        let model = model(doorMethods: { [] })
        await model.open()
        #expect(model.noDoorMethods)
        #expect(model.cannotPay)
        await model.pay()
        #expect(await repository.log.charges.isEmpty)
        #expect(BoxOfficeText.noDoorMethods == "Este evento no acepta efectivo ni terminal en puerta: aquí no se le puede cobrar.")
    }

    @Test func aMethodTheEventDoesNotTakeIsNotSent() async {
        let model = model(doorMethods: { [.cash] })
        await model.open()
        model.method = .terminal
        model.reference = "T-1"
        await model.pay()
        #expect(await repository.log.charges.isEmpty)
    }

    @Test func theListSaysTheTotalWhatWasPaidAndWhetherAPartIsOffered() {
        let ahead = model(withMoney(payBy: doorNow.addingTimeInterval(86_400)))
        #expect(ahead.figures == "Total $500 · pagado $250")
        #expect(ahead.offersPartial, "Su fecha límite de pago está por delante")
        #expect(!model(withMoney(payBy: doorNow.addingTimeInterval(-60))).offersPartial, "Ya pasó: se paga completo")
        #expect(!model(withMoney(payBy: nil)).offersPartial, "Sin fecha límite: se paga completo")
        let before9c = model()
        #expect(before9c.figures == nil, "Una lista guardada antes no lo dice")
        #expect(before9c.offersPartial, "La lista no lo dice: lo decide la API")
    }

    @Test func aMethodTheEventNoLongerTakesIsSaid() async {
        let model = model()
        await pay(model, answer: .refused(PaymentRefusal(reason: .methodNotAllowed, balanceDueCents: 25000, message: "x")))
        #expect(model.problem == "Este evento no acepta esa forma de pago en puerta.")
        #expect(!model.cannotPay, "Con otra forma de pago sí")
        #expect(model.pending == nil)
    }

    @Test func aReviewedPaymentThatChargedWithoutMyBoxOfficeOverItIsCharged() async {
        let model = model()
        let found = DoorCharge(
            operation: .payment, registrationId: "r_2",
            payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow),
            limited: true, sale: nil, recorded: nil
        )
        await reviewedAfterNotFound(model, lookups: [found])
        #expect(model.limitedCharge)
        #expect(model.resultTitle == "Cobrado")
        #expect(model.summary == "Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos.")
        #expect(model.pending == nil)
        #expect(!model.canEdit, "Ya cobró: no se cobra otra vez")
        #expect(await lists.load(eventId: "ev_1")?.registrations.first { $0.id == "r_2" } == pending, "La lista no se toca")
    }

    @Test func aLimitedPaymentWhoseRegistrationWasCancelledAfterSaysBoth() async {
        let model = model()
        await pay(model, answer: .recorded(PaymentRecorded(
            registrationId: "r_2", status: .cancelled, totalCents: 25000, amountPaidCents: 25000, balanceDueCents: 0,
            payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow),
            registration: nil, tickets: [], limited: true
        )))
        #expect(model.resultTitle == "Cancelado")
        #expect(!model.resultIsGood)
        #expect(model.summary == "Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos. El cobro sí quedó registrado, pero después se canceló el registro: ese dinero se devuelve.")
        #expect(await lists.load(eventId: "ev_1")?.registrations.first { $0.id == "r_2" } == pending, "`limited`: la lista no se toca")
        // Resuelto desde otra pantalla, lo mismo.
        guard case .recorded(let recorded) = PaymentOutcome.recorded(PaymentRecorded(
            registrationId: "r_2", status: .cancelled, totalCents: 25000, amountPaidCents: 25000, balanceDueCents: 0,
            payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow),
            registration: nil, tickets: [], limited: true
        )) else { return }
        #expect(BoxOfficeText.resolved(.recorded(recorded)) == "Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos. El cobro sí quedó registrado, pero después se canceló el registro: ese dinero se devuelve. Ya puedes cobrar aquí.")
    }

    @Test func aReviewedPaymentWithoutAChargeOnItsKeyIsNotChargedAndCanBeChargedAgain() async {
        let model = model()
        await reviewedAfterNotFound(model, lookups: [nil, nil])
        #expect(model.problem == "El cobro que estaba sin confirmar no se registró: el servidor no tiene ningún cobro con su llave. Si recibiste el dinero, vuelve a cobrarlo para que quede registrado.")
        #expect(model.pending == nil)
        #expect(model.canEdit)
        #expect(await repository.log.asked.count == 2, "Se preguntó, se esperó y se preguntó otra vez")
    }

    @Test func inACancelledEventItIsNotChargedAndSaysWhy() async {
        me.value = profile([StaffEvent(
            id: "ev_1", title: LocalizedText(es: "Obra de Navidad"), startsOn: CalendarDay(year: 2026, month: 12, day: 12),
            endsOn: CalendarDay(year: 2026, month: 12, day: 12), grants: [grant(.boxOffice)], cancelled: true
        )])
        let model = model()
        #expect(!model.hasPermission)
        #expect(model.closedNotice == "La iglesia canceló este evento: ya no se vende ni se cobra en puerta.")
        await model.pay()
        #expect(await repository.log.charges.isEmpty)
    }
}

@MainActor
@Suite("Servidores: vender en puerta, lo del 9c")
struct BoxOffice9cTests {
    let session = FakeStaffSession()
    let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1")])])
    let chargeStore = MemoryPendingChargeStore()
    let online = Online()
    let keys = KeyMaker()
    let me: ProfileBox
    let fake: FakeStaffRepository
    let repository: GatedBoxOffice
    let clock = Clock(ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 17)) ?? Date())
    let charges: PendingCharges

    init() {
        me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.boxOffice), grant(.checkin)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))]))
        fake = FakeStaffRepository(assignments: [CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(.perSession)]])
        repository = GatedBoxOffice(fake)
        charges = PendingCharges(
            store: chargeStore, session: session, repository: repository,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()),
            now: { [clock] in clock.now }, makeKey: { [keys] in keys.next() }, sleep: { _ in }
        )
    }

    func quoted() async -> BoxOfficeViewModel {
        let me = me
        let online = online
        let clock = clock
        let model = BoxOfficeViewModel(
            eventId: "ev_1", repository: repository, charges: charges, session: session, profile: { me.value },
            isOnline: { online.value }, now: { clock.now }
        )
        await model.open()
        model.sessionId = "se_6"
        model.people[0].name = "Karla Ibarra"
        await model.requestQuote()
        model.startCharge()
        return model
    }

    func sale(limited: Bool = false, similar: SimilarSale? = nil) -> BoxOfficeSaleOutcome {
        guard case .sold(let sold) = soldOutcome(total: 35000, people: ["Karla Ibarra"]) else { return soldOutcome() }
        return .sold(BoxOfficeSale(
            totalCents: sold.totalCents, payment: sold.payment, registration: sold.registration, tickets: limited ? [] : sold.tickets,
            limited: limited, similarRecentSale: similar
        ))
    }

    @Test func aSimilarRecentSaleIsSaidWithoutNamesAndItsOwnerApart() async throws {
        let model = await quoted()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        let similar = SimilarSale(registrationId: "r_1", soldAt: clock.now.addingTimeInterval(-120), totalCents: 35000)
        await repository.sales.answer(sale(similar: similar))
        await charging.value
        #expect(model.step == .sold, "No bloquea ni deshace nada")
        let notice = try #require(model.soldNotices.first)
        #expect(notice.hasPrefix("Hace poco se vendió algo igual (el "))
        #expect(notice.contains("por $350"))
        #expect(!notice.contains("Daniel"), "Los avisos no llevan nombres")
        #expect(model.similarSaleOwner == "La otra quedó a nombre de Daniel Ramírez.", "De la lista guardada")
        #expect(model.canAdmitSale)

        // Otra venta: el aviso no se queda.
        model.startOver()
        #expect(model.soldNotices.isEmpty)
        #expect(model.similarSaleOwner == nil)
    }

    @Test func aSimilarSaleNotInTheListHasNoOwner() async throws {
        let model = await quoted()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(sale(similar: SimilarSale(registrationId: "r_fuera", soldAt: clock.now, totalCents: 35000)))
        await charging.value
        #expect(model.soldNotices.count == 1)
        #expect(model.similarSaleOwner == nil)
    }

    @Test func aReviewedSaleWithoutMyBoxOfficeOverItShowsNoPeopleNorAdmits() async throws {
        let model = await quoted()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await first.value
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(sale(limited: true))
        await review.value
        #expect(model.step == .sold)
        #expect(model.soldNotices == ["Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos."])
        #expect(!model.canAdmitSale, "Sin sus personas no se marca su entrada")
        #expect(await lists.load(eventId: "ev_1")?.registrations.map(\.id) == ["r_1"], "Nunca entra a la lista guardada")
    }

    @Test func aReviewedSaleWhoseRegistrationWasCancelledAfterSaysSoAndDoesNotAdmit() async throws {
        let model = await quoted()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await first.value
        guard case .sold(let sold) = sale() else { return }
        let r = sold.registration
        let cancelled = RosterRegistration(
            id: r.id, status: .cancelled, sessionId: r.sessionId, contactName: r.contactName, phoneLast4: r.phoneLast4,
            paymentState: r.paymentState, amountDueCents: 0, attendees: r.attendees,
            tickets: r.tickets.map { RosterTicket(id: $0.id, kind: $0.kind, status: .void, codeHash: $0.codeHash, attendeeId: $0.attendeeId) },
            checkins: [], credentials: []
        )
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(.sold(BoxOfficeSale(
            totalCents: sold.totalCents, payment: sold.payment, registration: cancelled,
            tickets: sold.tickets.map { SoldTicket(id: $0.id, kind: $0.kind, status: .void, attendeeId: $0.attendeeId, codeHash: $0.codeHash, code: $0.code) }
        )))
        await review.value
        #expect(model.step == .sold)
        #expect(model.soldNotices == ["El cobro sí quedó registrado, pero después se canceló el registro: ese dinero se devuelve."])
        #expect(!model.canAdmitSale)
        #expect(await lists.load(eventId: "ev_1")?.registrations.map(\.id) == ["r_1"], "Cancelado: no entra a la lista")
    }

    @Test func aReviewedSaleFoundByItsKeyWithoutDetailsStartsOver() async throws {
        let model = await quoted()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await first.value
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.failed, code: "permission_denied"))
        await repository.lookups.requested()
        await repository.lookups.answer(DoorCharge(
            operation: .sale, registrationId: "r_door",
            payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 35000, reference: nil, createdAt: clock.now),
            limited: true, sale: nil, recorded: nil
        ))
        await review.value
        #expect(model.pending == nil)
        #expect(model.step == .people, "Ya cobró: se empieza otra venta")
        #expect(model.notice == "Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos.")
    }

    @Test func aFreeSaleNeverSendsTheTerminal() async throws {
        await fake.setQuote(.quote(BoxOfficeQuote(
            totalCents: 0, currency: "MXN", lines: [BoxOfficeQuote.Line(personId: nil, name: "Karla Ibarra", priceLabel: nil, amountCents: 0)],
            methods: [], places: 1, placesLeft: nil
        )))
        let model = await quoted()
        model.method = .terminal
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(sale())
        await charging.value
        #expect(model.fieldErrors["reference"] == nil, "Sin costo no se pide folio")
        #expect(await repository.log.charges.first?.payment == DoorPaymentInput(method: .cash, reference: nil))
    }

    @Test func thePhoneFollowsTheOneRuleOfTheAPIBeforeSendingAndGoesTrimmed() async throws {
        let me = me
        let model = BoxOfficeViewModel(
            eventId: "ev_1", repository: repository, charges: charges, session: session, profile: { me.value }, isOnline: { true },
            now: { [clock] in clock.now }
        )
        await model.open()
        model.sessionId = "se_6"
        model.people[0].name = "Karla Ibarra"
        model.addPerson()
        model.people[1].name = "Sofía Ibarra"
        for bad in ["8112", "81-1234-567a", "+52 81 1234 5678 9012 3", "81\n12345678"] {
            model.people[1].phone = bad
            await model.requestQuote()
            #expect(model.fieldErrors == ["phone.1": PhoneNumber.problem], "\(bad)")
            #expect(model.step == .people)
        }
        #expect(await fake.quotes.isEmpty, "No se manda")
        model.people[0].phone = "  (81) 1234-5678\n"
        model.people[1].phone = "+52 81 1234 5678"
        await model.requestQuote()
        #expect(model.fieldErrors.isEmpty)
        #expect(model.step == .quote)
        #expect(await fake.quotes.first?.request.people.map(\.phone) == ["(81) 1234-5678", "+52 81 1234 5678"], "Recortado, como lo recorta la API")
    }

    @Test func inACancelledEventItIsNotSoldAndSaysWhy() async {
        me.value = profile([StaffEvent(
            id: "ev_1", title: LocalizedText(es: "Obra de Navidad"), startsOn: CalendarDay(year: 2026, month: 12, day: 12),
            endsOn: CalendarDay(year: 2026, month: 12, day: 13), grants: [grant(.boxOffice)], cancelled: true
        )])
        let me = me
        let model = BoxOfficeViewModel(
            eventId: "ev_1", repository: repository, charges: charges, session: session, profile: { me.value }, isOnline: { true },
            now: { doorNow }
        )
        #expect(model.closedNotice == "La iglesia canceló este evento: ya no se vende ni se cobra en puerta.")
    }
}

@MainActor
@Suite("Servidores: un evento cancelado y buscar con solo Taquilla")
struct CancelledAndBoxOfficeOnlyTests {
    let session = FakeStaffSession()
    let store = MemoryRosterStore()

    static func cancelled(_ grants: [StaffGrant]) -> StaffEvent {
        StaffEvent(
            id: "ev_1", title: LocalizedText(es: "Obra de Navidad"), startsOn: CalendarDay(year: 2026, month: 12, day: 12),
            endsOn: CalendarDay(year: 2026, month: 12, day: 12), grants: grants, cancelled: true
        )
    }

    @Test func aCancelledEventInStaffMeIsSaidAndNotOperatedBeforeItsDetailsArrive() {
        let mine = profile([Self.cancelled([grant(.checkin), grant(.boxOffice)])])
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: FakeStaffRepository(), rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository()),
            session: session, profile: { mine }, now: { december12 }
        )
        #expect(model.details == nil)
        #expect(model.isCancelled)
        #expect(model.canCheckIn, "La lista se puede ver")
        #expect(!model.canScan)
        #expect(!model.canSell)
        #expect(!(mine.event("ev_1")?.canCollect(sessionId: nil, sessionDayId: nil, at: december12) ?? true))

        let open = profile([staffEvent(grants: [grant(.checkin), grant(.boxOffice)])])
        let standing = StaffEventViewModel(
            eventId: "ev_1", repository: FakeStaffRepository(), rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository()),
            session: session, profile: { open }, now: { december12 }
        )
        #expect(standing.canScan)
        #expect(standing.canSell)
    }

    @Test func myEventsSayWhichOneWasCancelled() {
        let model = StaffEventsViewModel(
            profile: { profile([Self.cancelled([grant(.checkin)]), staffEvent("ev_2", grants: [grant(.checkin)])]) }, refresh: {}, now: { december12 }
        )
        #expect(model.rows.map(\.isCancelled) == [true, false])
    }

    func list(_ grants: [StaffGrant], repository: FakeStaffRepository = FakeStaffRepository()) -> RosterViewModel {
        let mine = profile([staffEvent(grants: grants)])
        return RosterViewModel(
            eventId: "ev_1", title: "Obra de Navidad", repository: repository,
            rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository(), now: { december12 }),
            session: session, profile: { mine }, now: { december12 }, sleep: { _ in throw CancellationError() }
        )
    }

    @Test func withOnlyBoxOfficeTheServerIsSearchedToCharge() async {
        let repository = FakeStaffRepository()
        let model = list([grant(.boxOffice)], repository: repository)
        #expect(!model.canCheckIn)
        #expect(model.canSell)
        let notice = model.rosterNotice(at: december12)
        #expect(notice?.text == "Sin el permiso de Entrada no hay lista en el teléfono: busca en el servidor a quien vas a cobrarle. Los resultados no traen sus boletos ni entradas.")
        #expect(notice?.isWarning == false)
        model.query = "Laura"
        #expect(model.canSearchServer)
        await model.searchServer()
        #expect(model.serverRows != nil)
        #expect(await repository.searches == ["Laura"])

        let nothing = list([grant(.totals)])
        nothing.query = "Laura"
        #expect(!nothing.canSearchServer)
        #expect(nothing.rosterNotice(at: december12)?.isWarning == true)
    }
}
