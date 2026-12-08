import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// La taquilla de la API con la venta y el cobro que contesta la prueba; lo demás, el repositorio falso.
final class GatedBoxOffice: StaffRepository, BoxOfficeRepository, Sendable {
    let fake: FakeStaffRepository
    let sales = Gate<BoxOfficeSaleOutcome>()
    let payments = Gate<PaymentOutcome>()
    /// Con `gatesDays`, los eventos de una fecha también los contesta la prueba.
    let days = Gate<[StaffAssignment]>()
    let gatesDays: Bool
    let log = ChargeLog()

    init(_ fake: FakeStaffRepository, gatesDays: Bool = false) {
        self.fake = fake
        self.gatesDays = gatesDays
    }

    func me() async throws -> StaffProfile { try await fake.me() }
    func assignments(on date: CalendarDay) async throws -> [StaffAssignment] {
        gatesDays ? try await days.wait() : try await fake.assignments(on: date)
    }
    func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        try await fake.requestAccess(eventId: eventId, permission: permission)
    }
    func search(eventId: String, query: String) async throws -> [RosterRegistration] { try await fake.search(eventId: eventId, query: query) }
    func quote(_ request: BoxOfficeRequest, expectedTotalCents: Int?) async throws -> BoxOfficeQuoteOutcome {
        try await fake.quote(request, expectedTotalCents: expectedTotalCents)
    }

    func sell(_ request: BoxOfficeRequest, expectedTotalCents: Int, payment: DoorPaymentInput, idempotencyKey: UUID) async throws -> BoxOfficeSaleOutcome {
        await log.add(.init(key: idempotencyKey, request: request, expectedTotalCents: expectedTotalCents, payment: payment, amountCents: nil))
        return try await sales.wait()
    }

    func recordPayment(_ request: PaymentRequest, idempotencyKey: UUID) async throws -> PaymentOutcome {
        await log.add(.init(key: idempotencyKey, request: nil, expectedTotalCents: nil, payment: request.payment, amountCents: request.amountCents))
        return try await payments.wait()
    }
}

/// Lo que se mandó a cobrar, en orden, con su llave.
actor ChargeLog {
    struct Charge: Equatable {
        let key: UUID
        let request: BoxOfficeRequest?
        let expectedTotalCents: Int?
        let payment: DoorPaymentInput
        let amountCents: Int?
    }

    private(set) var charges: [Charge] = []

    func add(_ charge: Charge) { charges.append(charge) }
}

/// Una venta hecha, como la contestaría la API.
func soldOutcome(_ registrationId: String = "r_door", total: Int = 70000, people: [String] = ["Karla Ibarra", "Sofía Ibarra"]) -> BoxOfficeSaleOutcome {
    let attendees = people.enumerated().map { RosterAttendee(id: "\(registrationId)_a\($0.offset)", name: $0.element, isActive: true) }
    let tickets = attendees.map { SoldTicket(id: "t_\($0.id)", kind: .pass, status: .active, attendeeId: $0.id, codeHash: "hash-\($0.id)", code: "AMS1.k1.\($0.id)") }
    return .sold(BoxOfficeSale(
        totalCents: total,
        payment: DoorPayment(id: "pay_1", method: .cash, amountCents: total, reference: nil, createdAt: doorNow),
        registration: RosterRegistration(
            id: registrationId, status: .confirmed, sessionId: "se_6", contactName: people[0], phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: attendees,
            tickets: tickets.map { RosterTicket(id: $0.id, kind: $0.kind, status: $0.status, codeHash: $0.codeHash, attendeeId: $0.attendeeId) },
            checkins: [], credentials: []
        ),
        tickets: tickets
    ))
}

@MainActor
@Suite("Servidores: vender en puerta")
struct BoxOfficeTests {
    let session = FakeStaffSession()
    let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1")])])
    let online = Online()
    let keys = KeyMaker()
    let me: ProfileBox
    let fake: FakeStaffRepository
    let repository: GatedBoxOffice
    let clock = Clock(ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 17)) ?? Date())

    init() {
        me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.boxOffice), grant(.checkin)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))]))
        fake = FakeStaffRepository(assignments: [CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(.perSession)]])
        repository = GatedBoxOffice(fake)
    }

    func model(repository: GatedBoxOffice? = nil, store: (any RosterStore)? = nil) -> BoxOfficeViewModel {
        let me = me
        let online = online
        let keys = keys
        let clock = clock
        return BoxOfficeViewModel(
            eventId: "ev_1",
            repository: repository ?? self.repository,
            rosters: OfflineRosters(store: store ?? lists, session: session, repository: FakeStaffRepository()),
            session: session,
            profile: { me.value },
            isOnline: { online.value },
            now: { clock.now },
            makeKey: { keys.next() }
        )
    }

    /// Abierta, con la función de las 6 p.m., dos personas y la cotización a la vista.
    func quoted(store: (any RosterStore)? = nil) async -> BoxOfficeViewModel {
        let model = model(store: store)
        await model.open()
        model.sessionId = "se_6"
        model.people[0].name = "Karla Ibarra"
        model.people[0].phone = "8112345678"
        model.addPerson()
        model.people[1].name = "Sofía Ibarra"
        model.people[1].hasBirthDate = true
        model.people[1].birthDate = CalendarDay(year: 2018, month: 3, day: 9).date!
        await model.requestQuote()
        return model
    }

    // MARK: - Paso por paso

    @Test func onlyTodaysSessionsThatStillSellWithinMyBoxOfficeAreOffered() async {
        // Mi Taquilla es solo de la función de las 8 p.m.; la de las 6 p.m. es de otro y la del 13 se canceló.
        me.value = profile([staffEvent("ev_1", grants: [grant(.boxOffice, sessionId: "se_8")], endsOn: CalendarDay(year: 2026, month: 12, day: 13))])
        let model = model()
        await model.open()
        #expect(model.needsSession)
        #expect(model.sessionOptions.map(\.id) == ["se_8"])
        #expect(model.sessionId == "se_8", "Una sola: ya elegida")

        // Pasada la función (sin hora de fin: hasta que acaba su día), ya no.
        #expect(BoxOfficeViewModel.stillSells(model.sessionOptions[0], at: clock.now))
        let tomorrow = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 0, minute: 1))!
        #expect(!BoxOfficeViewModel.stillSells(model.sessionOptions[0], at: tomorrow))
    }

    @Test func peopleThenTheQuoteThenTheChargeThenSold() async throws {
        let model = await quoted()
        #expect(model.step == .quote)
        let quote = try #require(model.quote)
        #expect(quote.totalCents == 70000)
        #expect(quote.lines.map(\.name) == ["Karla Ibarra", "Sofía Ibarra"])
        #expect(model.placesLeft == "Quedan 20 lugares")
        #expect(model.methodOptions == [.cash, .terminal])
        let asked = try #require(await fake.quotes.last)
        #expect(asked.request.people == [
            WalkIn(name: "Karla Ibarra", phone: "8112345678"),
            WalkIn(name: "Sofía Ibarra", birthDate: CalendarDay(year: 2018, month: 3, day: 9)),
        ])
        #expect(asked.request.sessionId == "se_6")
        #expect(asked.expectedTotalCents == nil)

        model.startCharge()
        #expect(model.step == .charge)
        #expect(model.chargeTitle == "Cobrar $700")
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        #expect(model.isSending)
        #expect(!model.canLeave, "Con el cobro en camino no se sale")
        await repository.sales.answer(soldOutcome())
        await charging.value
        #expect(model.step == .sold)
        #expect(model.sale?.tickets.count == 2)
        let charge = try #require(await repository.log.charges.first)
        #expect(charge.expectedTotalCents == 70000, "El total cotizado")
        #expect(charge.payment == DoorPaymentInput(method: .cash, reference: nil))
        #expect(charge.key == KeyMaker.key(1))
    }

    @Test func theSoldRegistrationEntersTheSavedListWithoutWaitingForTheSync() async throws {
        let model = await quoted()
        model.startCharge()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome("r_door"))
        await charging.value
        let saved = try #require(await lists.load(eventId: "ev_1"))
        #expect(saved.registrations.map(\.id).contains("r_door"))
        #expect(saved.registrations.first { $0.id == "r_door" }?.tickets.map(\.codeHash) == ["hash-r_door_a0", "hash-r_door_a1"], "Su huella, no su código")
    }

    @Test func aTerminalNeedsItsFolioBeforeSending() async {
        let model = await quoted()
        model.startCharge()
        model.method = .terminal
        model.reference = "   "
        await model.charge()
        #expect(model.fieldErrors["reference"] == "Escribe el folio de la terminal.")
        #expect(await repository.log.charges.isEmpty)
    }

    @Test func withoutSignalNothingIsSentNorKeptForLater() async {
        let model = await quoted()
        model.startCharge()
        online.value = false
        await model.charge()
        #expect(model.problem == BoxOfficeText.offline)
        #expect(await repository.log.charges.isEmpty)
        #expect(!model.unknownOutcome)
        // Tampoco se cotiza sin red.
        model.editPeople()
        await model.requestQuote()
        #expect(model.step == .people)
    }

    // MARK: - Sin doble cobro

    @Test func withoutAnswerTheSameChargeIsReviewedWithTheSameKeyAndNothingCanChange() async throws {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await first.value
        #expect(model.unknownOutcome)
        #expect(model.problem == BoxOfficeText.unknown)
        #expect(!model.canLeave)
        #expect(!model.canEdit)
        // Nada se puede cambiar: ni personas, ni volver, ni otro cobro.
        model.addPerson()
        model.editPeople()
        model.backToQuote()
        #expect(model.people.count == 2)
        #expect(model.step == .charge)
        model.method = .terminal
        await model.charge()
        #expect(await repository.log.charges.count == 1, "«Cobrar» no manda otro")

        // «Revisar»: igual y con la misma llave.
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await review.value
        let charges = await repository.log.charges
        #expect(charges.count == 2)
        #expect(charges[1].key == charges[0].key)
        #expect(charges[1] == charges[0], "La misma venta, byte por byte")
        #expect(model.step == .sold)
        #expect(!model.unknownOutcome)
    }

    @Test func aNewSaleCarriesANewKeyEvenWithTheSameData() async throws {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome("r_a"))
        await first.value
        // Llegan otras dos personas que se llaman igual: es otra venta, aunque los datos sean los mismos.
        model.startOver()
        model.sessionId = "se_6"
        model.people[0].name = "Karla Ibarra"
        model.people[0].phone = "8112345678"
        model.addPerson()
        model.people[1].name = "Sofía Ibarra"
        model.people[1].hasBirthDate = true
        model.people[1].birthDate = CalendarDay(year: 2018, month: 3, day: 9).date!
        await model.requestQuote()
        model.startCharge()
        let second = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome("r_b"))
        await second.value
        let charges = await repository.log.charges
        #expect(charges[0].request == charges[1].request, "Los mismos datos")
        #expect(charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(2)], "Contestada la primera, la segunda lleva otra llave")
    }

    @Test func aDoubleTapSendsOneSale() async {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await model.charge()
        await model.review()
        await repository.sales.answer(soldOutcome())
        await first.value
        #expect(await repository.log.charges.count == 1)
    }

    @Test func aRepeatedFolioIsSaidNextToItAndTheNextTryCarriesANewKey() async {
        let model = await quoted()
        model.startCharge()
        model.method = .terminal
        model.reference = "A-123"
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(StaffRejected(
            message: "Ese folio ya se registró en otro pago.",
            fields: ["input.payment.reference": "Ese folio ya se registró en otro pago."]
        ))
        await first.value
        #expect(model.fieldErrors == ["reference": "Ese folio ya se registró en otro pago."])
        #expect(model.step == .charge)
        #expect(!model.unknownOutcome, "La API contestó: no cobró")
        model.reference = "A-124"
        let second = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await second.value
        let charges = await repository.log.charges
        #expect(charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(2)])
        #expect(charges[1].payment.reference == "A-124")
    }

    @Test func whatTheAPIDoesNotAcceptOfAPersonIsSaidNextToThatPerson() async {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(StaffRejected(message: "Celular inválido.", fields: ["input.attendees.1.phone": "Celular inválido."]))
        await first.value
        #expect(model.fieldErrors == ["phone.1": "Celular inválido."])
        #expect(model.step == .people)
    }

    // MARK: - Rechazos

    @Test func aPriceThatChangedGoesBackToTheQuoteWithTheNewPrice() async throws {
        let model = await quoted()
        model.startCharge()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        // Cerró el precio anticipado: ahora son $400 por persona.
        await fake.setQuote(.quote(BoxOfficeQuote(
            totalCents: 80000, currency: "MXN",
            lines: [
                .init(personId: nil, name: "Karla Ibarra", priceLabel: nil, amountCents: 40000),
                .init(personId: nil, name: "Sofía Ibarra", priceLabel: nil, amountCents: 40000),
            ],
            methods: [.cash], places: 2, placesLeft: nil
        )))
        await repository.sales.answer(.refused(.priceChanged(newTotalCents: 80000)))
        await charging.value
        #expect(model.step == .quote)
        #expect(model.quote?.totalCents == 80000)
        #expect(model.problem == "El precio cambió: ahora el total es $800. Revísalo antes de cobrar.")
        #expect(model.previousTotalCents == 70000)
        // Se cobra con el total nuevo y otra llave (la anterior ya tuvo respuesta).
        model.startCharge()
        let again = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome(total: 80000))
        await again.value
        let charges = await repository.log.charges
        #expect(charges[1].expectedTotalCents == 80000)
        #expect(charges[1].key != charges[0].key)
    }

    @Test(arguments: [
        (BoxOfficeRefusal.alreadyRegistered(registrationId: "r_9"), BoxOfficeViewModel.Step.people),
        (.partyTooLarge(maxPartySize: 6), .people),
        (.eventFull, .quote),
        (.notOpen(message: "Esa función ya terminó."), .quote),
        (.paymentMethodNotAllowed(allowed: [.cash, .card], message: "Este evento no acepta pago con terminal."), .charge),
    ])
    func eachRefusalOfTheSaleHasItsTextAndItsWayOut(refusal: BoxOfficeRefusal, step: BoxOfficeViewModel.Step) async {
        let model = await quoted()
        model.startCharge()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(.refused(refusal))
        await charging.value
        #expect(model.problem == BoxOfficeText.refusal(refusal))
        #expect(model.step == step)
        #expect(model.canEdit, "Contestada: se puede corregir")
    }

    @Test func theTextOfEachRefusal() {
        #expect(BoxOfficeText.refusal(.eventFull) == "Ya no hay lugares para tantas personas.")
        #expect(BoxOfficeText.refusal(.notOpen(message: "Esa función ya terminó.")) == "Esa función ya terminó.")
        #expect(BoxOfficeText.refusal(.partyTooLarge(maxPartySize: 6)) == "Se pueden registrar hasta 6 personas a la vez. Divide el grupo en dos ventas.")
        #expect(BoxOfficeText.refusal(.paymentMethodNotAllowed(allowed: [.cash, .card], message: "")) == "Este evento acepta en puerta: efectivo.")
        #expect(BoxOfficeText.refusal(.paymentMethodNotAllowed(allowed: [.card], message: "")) == "Este evento no acepta pago en puerta.")
        #expect(BoxOfficeText.refusal(.alreadyRegistered(registrationId: nil)).hasPrefix("Alguien de este grupo ya tiene lugar"))
    }

    @Test func aRefusedQuoteStaysWithThePeople() async {
        await fake.setQuote(.refused(.eventFull))
        let model = await quoted()
        #expect(model.step == .people)
        #expect(model.quote == nil)
        #expect(model.problem == "Ya no hay lugares para tantas personas.")
    }

    // MARK: - Permisos y sesión

    @Test func losingTheBoxOfficeMidUseClosesTheSection() async {
        let model = await quoted()
        model.startCharge()
        me.value = profile([staffEvent("ev_1", grants: [grant(.checkin)])])
        #expect(model.closedNotice == BoxOfficeText.noPermission)
        await model.charge()
        #expect(await repository.log.charges.isEmpty)
    }

    @Test func losingItWithAChargeWithoutAnswerSaysToCheck() async {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.failed))
        await first.value
        me.value = profile([])
        #expect(model.closedNotice == BoxOfficeText.noPermissionWithUnknown)
    }

    @Test func anAnswerThatArrivesWithAnotherSessionIsNotShownNorTouchesTheList() async throws {
        let model = await quoted()
        model.startCharge()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        session.switchAccount()
        await repository.sales.answer(soldOutcome("r_ajeno"))
        await charging.value
        #expect(model.sale == nil)
        #expect(model.step != .sold)
        #expect(try #require(await lists.load(eventId: "ev_1")).registrations.map(\.id) == ["r_1"])
    }

    @Test func theSessionsOfTodayThatArriveWithAnotherSessionAreNotShown() async {
        let gated = GatedBoxOffice(fake, gatesDays: true)
        let model = model(repository: gated)
        let opening = Task { await model.open() }
        await gated.days.requested()
        session.switchAccount()
        await gated.days.answer([scannerAssignment(.perSession)])
        await opening.value
        #expect(model.sessionOptions.isEmpty)
        #expect(!model.needsSession)
    }

    @Test func aSessionThatChangesWhileTheSaleIsWrittenDoesNotShowIt() async {
        let slow = SlowSaveStore()
        let preload = Task { await slow.save(doorRoster([doorRegistration("r_1")])) }
        await slow.saves.requested()
        await slow.saves.answer(true)
        _ = await preload.value
        let model = await quoted(store: slow)
        model.startCharge()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome("r_door"))
        // Se está escribiendo en la lista guardada cuando cambia la cuenta.
        await slow.saves.requested()
        session.switchAccount()
        await slow.saves.answer(true)
        await charging.value
        #expect(model.sale == nil)
        #expect(model.step != .sold)
    }

    @Test func leavingWithoutReviewingIsConfirmedAndForgetsTheKey() async {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await first.value
        model.abandonUnknown()
        #expect(!model.unknownOutcome)
        #expect(model.step == .people)
        #expect(model.canLeave)
    }
}
