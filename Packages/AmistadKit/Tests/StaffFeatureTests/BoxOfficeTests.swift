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
    /// Con `gatesDays`, el evento (`staffEvent`) también lo contesta la prueba.
    let days = Gate<StaffAssignment>()
    let gatesDays: Bool
    /// Lo que contesta preguntar por una llave (`staffPaymentByKey`).
    let lookups = Gate<DoorCharge?>()
    let log = ChargeLog()

    init(_ fake: FakeStaffRepository, gatesDays: Bool = false) {
        self.fake = fake
        self.gatesDays = gatesDays
    }

    func me() async throws -> StaffProfile { try await fake.me() }
    func assignments(on date: CalendarDay) async throws -> [StaffAssignment] { try await fake.assignments(on: date) }
    func event(id: String) async throws -> StaffAssignment {
        gatesDays ? try await days.wait() : try await fake.event(id: id)
    }
    func charge(eventId: String, key: UUID) async throws -> DoorCharge? {
        await log.ask(key)
        return try await lookups.wait()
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
    /// Las llaves por las que se preguntó (`staffPaymentByKey`), en orden.
    private(set) var asked: [UUID] = []

    func add(_ charge: Charge) { charges.append(charge) }
    func ask(_ key: UUID) { asked.append(key) }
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
            now: { [clock] in clock.now }, makeKey: { [keys] in keys.next() }
        )
    }

    /// Los cobros sin confirmar sobre otro almacén (de la lista o de los cobros): reiniciar la app es esto, sobre el
    /// mismo archivo.
    func charges(lists: (any RosterStore)? = nil, store: (any PendingChargeStore)? = nil, repository: GatedBoxOffice? = nil) -> PendingCharges {
        let clock = clock
        let keys = keys
        return PendingCharges(
            store: store ?? chargeStore, session: session, repository: repository ?? self.repository,
            rosters: OfflineRosters(store: lists ?? self.lists, session: session, repository: FakeStaffRepository()),
            now: { clock.now }, makeKey: { keys.next() }
        )
    }

    func model(repository: GatedBoxOffice? = nil, charges: PendingCharges? = nil) -> BoxOfficeViewModel {
        let me = me
        let online = online
        let clock = clock
        return BoxOfficeViewModel(
            eventId: "ev_1",
            repository: repository ?? self.repository,
            charges: charges ?? self.charges,
            session: session,
            profile: { me.value },
            isOnline: { online.value },
            now: { clock.now }
        )
    }

    /// Abierta, con la función de las 6 p.m., dos personas y la cotización a la vista.
    func quoted(charges: PendingCharges? = nil) async -> BoxOfficeViewModel {
        let model = model(charges: charges)
        await model.open()
        model.sessionId = "se_6"
        model.people[0].name = "Karla Ibarra"
        model.people[0].phone = "8112345678"
        model.addPerson()
        model.people[1].name = "Sofía Ibarra"
        model.people[1].birthDate = CalendarDay(year: 2018, month: 3, day: 9)
        await model.requestQuote()
        return model
    }

    /// Cotizada y cobrada sin respuesta: queda un cobro sin confirmar.
    func unanswered(charges: PendingCharges? = nil) async -> BoxOfficeViewModel {
        let model = await quoted(charges: charges)
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await first.value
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
        #expect(await fake.eventRequests == ["ev_1"], "El evento entero, en una consulta (`staffEvent`)")
        #expect(await fake.assignmentRequests.isEmpty, "Ya no día por día")

        // Pasada la función (sin hora de fin: hasta que acaba su día), ya no.
        #expect(BoxOfficeViewModel.stillSells(model.sessionOptions[0], at: clock.now))
        let tomorrow = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 0, minute: 1))!
        #expect(!BoxOfficeViewModel.stillSells(model.sessionOptions[0], at: tomorrow))
    }

    @Test func withoutSessionsTodayTheNextOnesThatIKnowAreOffered() async {
        // Hoy (12) el evento no tiene funciones; mañana (13) sí: el servidor vende hoy la de mañana.
        let base = scannerAssignment(.perSession, day: 13)
        let tomorrow = StaffAssignment(
            id: base.id, title: base.title, startsOn: base.startsOn, endsOn: base.endsOn, cancelled: false, ticketing: base.ticketing,
            checkinMode: base.checkinMode, reentryAllowed: false, credentials: [], points: base.points, grants: [], days: base.days,
            sessions: base.sessions + [
                StaffSession(
                    id: "se_13", title: nil, startsAt: ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18))!,
                    endsAt: nil, dayId: "d_13", cancelled: false
                ),
            ]
        )
        let fake = FakeStaffRepository(assignments: [
            CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(.perSession, day: 1)],
            CalendarDay(year: 2026, month: 12, day: 13): [tomorrow],
        ])
        let model = model(repository: GatedBoxOffice(fake))
        await model.open()
        #expect(model.needsSession)
        #expect(model.sessionOptions.map(\.id) == ["se_13"], "La de mañana; la cancelada no")
        #expect(Set(model.sessions.map(\.id)) == ["se_x", "se_13"], "Las que se conocen, para la lista")
        #expect(!model.noSessionToSell)

        // Sin ninguna en los próximos días: se dice.
        let none = FakeStaffRepository(assignments: [
            CalendarDay(year: 2026, month: 12, day: 13): [scannerAssignment(.perSession, day: 13)],
        ])
        me.value = profile([staffEvent("ev_1", grants: [grant(.boxOffice, sessionId: "se_otra")], endsOn: CalendarDay(year: 2026, month: 12, day: 13))])
        let other = self.model(repository: GatedBoxOffice(none))
        await other.open()
        #expect(other.needsSession)
        #expect(other.sessionOptions.isEmpty)
        #expect(other.noSessionToSell)
    }

    @Test func theWholeEventArrivesInOneRequestWithItsDoorMethodsAndPrices() async {
        // Hoy (12) no hay función que vender; el 20, sí: llega con todo el evento, sin pedir día por día.
        let base = scannerAssignment(.perSession, day: 20)
        let later = StaffSession(
            id: "se_20", title: nil, startsAt: ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 18))!,
            endsAt: nil, dayId: "d_20", cancelled: false
        )
        let whole = StaffAssignment(
            id: base.id, title: base.title, startsOn: base.startsOn, endsOn: base.endsOn, cancelled: false, ticketing: base.ticketing,
            checkinMode: base.checkinMode, reentryAllowed: false, credentials: [], points: base.points, grants: [], days: base.days,
            sessions: [later], doorMethods: [.cash],
            doorPrices: [
                DoorPrice(kind: .door, label: LocalizedText(es: "General"), amountCents: 35000, ageMin: nil, ageMax: nil),
                DoorPrice(kind: .child, label: LocalizedText(es: "Niños"), amountCents: 15000, ageMin: 3, ageMax: 12),
            ]
        )
        me.value = profile([staffEvent("ev_1", grants: [grant(.boxOffice)], endsOn: CalendarDay(year: 2026, month: 12, day: 25))])
        let fake = FakeStaffRepository(assignments: [CalendarDay(year: 2026, month: 12, day: 20): [whole]])
        let model = model(repository: GatedBoxOffice(fake))
        await model.open()
        #expect(model.sessionOptions.map(\.id) == ["se_20"])
        #expect(await fake.eventRequests == ["ev_1"])
        #expect(await fake.assignmentRequests.isEmpty)
        #expect(model.methodOptions == [.cash], "Antes de cotizar: lo que el evento acepta en puerta")
        #expect(model.pricesNote == "General: $350 · Niños, de 3 a 12 años: $150")
    }

    @Test func openingWithoutSignalSaysItAndCanBeRetried() async {
        await fake.setFailure(AppError(.offline))
        online.value = false
        let model = model()
        await model.open()
        #expect(model.loadFailed)
        #expect(model.problem == BoxOfficeText.offline)
        await fake.setFailure(nil)
        online.value = true
        await model.open()
        #expect(!model.loadFailed)
        #expect(model.problem == nil)
        #expect(!model.sessionOptions.isEmpty)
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
        #expect(model.isCharging)
        #expect(!model.canLeave, "Con el cobro en camino no se sale")
        await repository.sales.answer(soldOutcome())
        await charging.value
        #expect(model.step == .sold)
        #expect(model.sale?.tickets.count == 2)
        #expect(model.pending == nil)
        #expect(model.canLeave)
        let charge = try #require(await repository.log.charges.first)
        #expect(charge.expectedTotalCents == 70000, "El total cotizado")
        #expect(charge.payment == DoorPaymentInput(method: .cash, reference: nil))
        #expect(charge.key == KeyMaker.key(1))
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") == .none, "Con respuesta, ya no queda guardado")
    }

    @Test func theBirthDateIsOnlySentIfTheCashierPutsIt() async throws {
        let model = model()
        await model.open()
        model.sessionId = "se_6"
        #expect(model.people[0].birthDate == nil, "Empieza vacía")
        model.people[0].name = "Karla Ibarra"
        model.addPerson()
        let second = model.people[1].id
        model.update(second) { $0.name = "Sofía Ibarra" }
        model.update(second) { $0.birthDate = CalendarDay(year: 2018, month: 3, day: 9) }
        await model.requestQuote()
        let asked = try #require(await fake.quotes.last)
        #expect(asked.request.people == [
            WalkIn(name: "Karla Ibarra"),
            WalkIn(name: "Sofía Ibarra", birthDate: CalendarDay(year: 2018, month: 3, day: 9)),
        ], "Sin fecha, precio de adulto: no se manda la de hoy")
    }

    @Test func eachPersonIsEditedByItsIdentityEvenAfterRemovingAnother() async {
        let model = model()
        await model.open()
        model.addPerson()
        model.addPerson()
        let ids = model.people.map(\.id)
        model.update(ids[2]) { $0.name = "Tercera" }
        // Se quita la primera con el campo de la tercera en uso: lo que se escribe sigue yendo a la tercera.
        model.removePerson(ids[0])
        model.update(ids[2]) { $0.name += " Persona" }
        #expect(model.person(ids[2])?.name == "Tercera Persona")
        #expect(model.people.map(\.id) == [ids[1], ids[2]])
        // Una que ya no está no cambia nada (ni se sale de la lista).
        model.update(ids[0]) { $0.name = "Nadie" }
        #expect(model.people.map(\.name) == ["", "Tercera Persona"])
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
        #expect(model.pending == nil)
        #expect(await chargeStore.saves == 0, "Nada guardado para después")
        // Tampoco se cotiza sin red.
        model.editPeople()
        await model.requestQuote()
        #expect(model.step == .people)
    }

    // MARK: - Sin doble cobro

    @Test func withoutAnswerTheSameChargeIsReviewedWithTheSameKeyAndNothingCanChange() async throws {
        let model = await unanswered()
        guard case .unconfirmed(let pending) = model.pending else {
            Issue.record("Queda un cobro sin confirmar")
            return
        }
        #expect(pending.key == KeyMaker.key(1))
        #expect(model.problem == nil, "Lo dice el cobro sin confirmar a la vista")
        #expect(model.canLeave, "Siempre hay salida: el cobro queda guardado")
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
        #expect(model.pending == nil)
    }

    @Test func aReviewWithoutAnswerAgainSaysSoAndWhenWasTheLastTry() async throws {
        let model = await unanswered()
        clock.now = clock.now.addingTimeInterval(20 * 60)
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.fail(URLError(.timedOut))
        await review.value
        guard case .unconfirmed(let pending) = model.pending else {
            Issue.record("Sigue sin confirmar")
            return
        }
        #expect(pending.attempts == 2)
        #expect(pending.lastSentAt == clock.now)
        #expect(model.pendingProblem == "Tampoco hubo respuesta esta vez (último intento: sábado 12 de diciembre, 5:20 p.m.). No cobres otra vez: revisa la señal y vuelve a tocar «Revisar».")
        #expect(BoxOfficeText.pendingDetails(pending).last == "2 intentos; el último, el sábado 12 de diciembre, 5:20 p.m.")
        // Con respuesta, ya no se dice.
        let again = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await again.value
        #expect(model.pendingProblem == nil)
        #expect(model.step == .sold)
    }

    @Test func aChargeWithoutAnswerSurvivesLeavingTheScreenAndBlocksTheEvent() async throws {
        let first = await unanswered()
        #expect(first.pending != nil)
        // Se sale de la pantalla («Salir»): no se olvida. Otra pantalla de taquilla del mismo evento (la otra pestaña,
        // un enlace) abre en el cobro sin confirmar y no deja vender.
        let second = model()
        await second.open()
        guard case .unconfirmed(let pending) = second.pending else {
            Issue.record("La taquilla abre en el cobro sin confirmar")
            return
        }
        #expect(pending.key == KeyMaker.key(1))
        #expect(!second.canEdit)
        #expect(!second.canQuote)
        second.sessionId = "se_6"
        second.people[0].name = "Otra Persona"
        await second.requestQuote()
        #expect(second.step == .people, "No se cotiza otra venta")

        // «Revisar» desde la otra: la misma llave y lo mismo que se mandó.
        let review = Task { await second.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await review.value
        let charges = await repository.log.charges
        #expect(charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(1)])
        #expect(charges[1] == charges[0])
        #expect(second.step == .sold)
        #expect(second.people.map(\.name) == ["Karla Ibarra", "Sofía Ibarra"], "La venta que se revisó")
        #expect(first.pending == nil, "Resuelto para las dos pantallas")
    }

    @Test func aChargeWithoutAnswerSurvivesRestartingTheApp() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("charges-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = charges(store: StaffFeature.chargeStore(directory: directory))
        _ = await unanswered(charges: before)

        // Se cierra la app: otro almacén y otros cobros sin confirmar, sobre el mismo archivo.
        let after = charges(store: StaffFeature.chargeStore(directory: directory))
        let model = model(charges: after)
        await model.open()
        guard case .unconfirmed(let pending) = model.pending else {
            Issue.record("Después de reiniciar sigue sin confirmar")
            return
        }
        #expect(pending.key == KeyMaker.key(1))
        #expect(pending.attempts == 1)
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await review.value
        let charges = await repository.log.charges
        #expect(charges.count == 2)
        #expect(charges[1] == charges[0], "La misma llave y la misma venta, byte por byte")
        #expect(model.step == .sold)
        #expect(await StaffFeature.chargeStore(directory: directory).load(owner: "cuenta-1", eventId: "ev_1") == .none)
    }

    @Test func daysLaterItIsStillReviewedWithTheSameKeyAndTheSameInput() async throws {
        // La API guarda la llave con la venta para siempre: ya no hay plazo de 6 h.
        let model = await unanswered()
        clock.now = clock.now.addingTimeInterval(30 * 24 * 3600)
        guard case .unconfirmed(let pending) = model.pending else {
            Issue.record("Sigue sin confirmar, y se puede revisar")
            return
        }
        #expect(BoxOfficeText.pendingDetails(pending) == [
            "Venta en puerta · 2 personas", "Karla Ibarra, Sofía Ibarra", "$700 en efectivo", "Salió el sábado 12 de diciembre, 5:00 p.m.",
        ])
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await review.value
        let charges = await repository.log.charges
        #expect(charges.count == 2, "Se reenvía")
        #expect(charges[1] == charges[0], "La misma llave y la misma venta")
        #expect(model.step == .sold)
        #expect(model.pending == nil)
        // Uno que todavía se puede revisar no se descarta.
        let other = await unanswered()
        await other.discardPending()
        #expect(other.pending != nil)
    }

    @Test func anotherAccountOnThePhoneDoesNotSeeItNorSendIt() async throws {
        _ = await unanswered()
        session.switchAccount()
        let theirs = model()
        await theirs.open()
        #expect(theirs.pending == nil)
        await theirs.review()
        #expect(await repository.log.charges.count == 1, "No lo manda con su sesión")
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") != .none, "Se queda para su cuenta")

        // Vuelve la primera cuenta: ahí sigue.
        session.account = "cuenta-1"
        session.isSignedIn = true
        let mine = model()
        await mine.open()
        guard case .unconfirmed(let pending) = mine.pending else {
            Issue.record("Sigue para su cuenta")
            return
        }
        #expect(pending.key == KeyMaker.key(1))
    }

    @Test func aPaymentWithoutAnswerAlsoBlocksTheBoxOfficeAndIsReviewedFromIt() async throws {
        let payment = CollectPaymentViewModel(
            eventId: "ev_1", registration: registration("r_2", "Laura Méndez", status: .pendingPayment, payment: .pending, due: 25000, sessionId: "se_6"), charges: charges, session: session, profile: { [me] in me.value },
            isOnline: { true }, now: { [clock] in clock.now }
        )
        payment.partial = true
        payment.amountText = "100"
        let paying = Task { await payment.pay() }
        await repository.payments.requested()
        await repository.payments.fail(URLError(.timedOut))
        await paying.value
        #expect(payment.pending != nil)

        let model = model()
        await model.open()
        guard case .unconfirmed(let pending) = model.pending, case .payment = pending.content else {
            Issue.record("La taquilla ve el pago sin confirmar")
            return
        }
        let review = Task { await model.review() }
        await repository.payments.requested()
        await repository.payments.answer(recordedOutcome(total: 25000, paid: 10000))
        await review.value
        let charges = await repository.log.charges
        #expect(charges.map(\.key) == [KeyMaker.key(1), KeyMaker.key(1)])
        #expect(charges[1] == charges[0])
        #expect(model.pending == nil)
        #expect(model.notice == "El cobro que estaba sin confirmar sí quedó registrado. Ya puedes cobrar aquí.")
        #expect(model.canEdit)
    }

    @Test func aChargeThatCannotBeWrittenFirstIsNotSent() async {
        let model = await quoted()
        model.startCharge()
        await chargeStore.setFailures(save: true)
        await model.charge()
        #expect(model.problem == BoxOfficeText.notSaved)
        #expect(await repository.log.charges.isEmpty, "Sin quedar escrito, no sale")
        #expect(model.pending == nil)
        #expect(model.canEdit)
    }

    @Test func whatIsDecidedBeforeRunningOnlyResolvesTheFirstSend() async throws {
        let unauthenticated = AppError(.unauthenticated, code: "unauthenticated")
        // La primera vez: no corrió y no hubo otra con esa llave: no se cobró.
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(unauthenticated)
        await first.value
        #expect(model.pending == nil)
        #expect(model.canEdit)

        // Sin respuesta y luego, al revisar, lo mismo: no dice nada del primer envío. Sigue sin confirmar.
        let second = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.offline))
        await second.value
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.fail(unauthenticated)
        await review.value
        guard case .unconfirmed(let pending) = model.pending else {
            Issue.record("Sigue sin confirmar")
            return
        }
        #expect(pending.key == KeyMaker.key(2))
        #expect(pending.attempts == 2)
    }

    /// Lo que la API rechaza antes de correr la operación (la operación no registrada, un documento que no pasa, una
    /// función apagada o sin configurar): no se cobró y no queda un cobro sin confirmar que bloquee el evento.
    @Test(arguments: ["unknown_operation", "invalid_operation", "feature_disabled", "not_configured"])
    func aRejectionBeforeRunningDidNotCharge(code: String) async throws {
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.failed, code: code))
        await first.value
        #expect(ChargeError.classify(AppError(.failed, code: code)) == .beforeRunning)
        #expect(model.pending == nil)
        #expect(model.canEdit)
        #expect(model.problem?.hasSuffix("No se cobró nada.") == true, "\(model.problem ?? "")")
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") == .none, "Nada guardado: no bloquea el evento")
    }

    /// «Mi cuenta» lleva al evento de cada cobro sin confirmar: los de esta cuenta, y solo mientras no se resuelvan.
    @Test func myAccountLeadsToEachEventWithAnUnconfirmedCharge() async {
        #expect(charges.eventIds.isEmpty)
        let model = await unanswered()
        #expect(charges.eventIds == ["ev_1"])
        #expect(ChargeText.review(eventTitle: "Retiro") == "Revisar el cobro sin confirmar · Retiro")

        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(.refused(.eventFull))
        await review.value
        #expect(charges.eventIds.isEmpty, "Resuelto: ya no lleva a ningún lado")
    }

    @Test func aKeyConflictIsAskedByTheKeyAndAnotherChargeIsLeftForThePanel() async throws {
        // `idempotency_conflict` no dice nada del cobro: se pregunta por la llave. Si es otro cobro, se revisa en el panel.
        let model = await unanswered()
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.fail(AppError(.failed, code: "idempotency_conflict"))
        await repository.lookups.requested()
        await repository.lookups.answer(DoorCharge(
            operation: .payment, registrationId: "r_otro",
            payment: DoorPayment(id: "pay_x", method: .cash, amountCents: 100, reference: nil, createdAt: doorNow), limited: false
        ))
        await review.value
        guard case .cannotConfirm(let charge?) = model.pending else {
            Issue.record("Otro cobro con su llave: se revisa en el panel")
            return
        }
        #expect(charge.keyConflict)
        #expect(charge.mismatch)
        await model.review()
        #expect(await repository.log.charges.count == 2, "No se vuelve a mandar")
        #expect(await repository.log.asked == [KeyMaker.key(1)], "Ni se vuelve a preguntar")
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
        model.people[1].birthDate = CalendarDay(year: 2018, month: 3, day: 9)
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
        // Otra pantalla del mismo evento tampoco manda otra mientras va en camino.
        let other = self.model()
        await other.open()
        await other.review()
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
        #expect(model.problem == nil, "Se ve junto al folio")
        #expect(model.pending == nil, "La API contestó: no cobró")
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
        #expect(model.problem == nil)
    }

    @Test func anErrorOfADataThatIsNotOnScreenIsSaidAtTheTop() async {
        // Pagando en efectivo, la API marca el folio; y una persona que ya no está en la pantalla.
        let model = await quoted()
        model.startCharge()
        let first = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(StaffRejected(message: "Revisa los datos.", fields: ["input.payment.reference": "Ese folio ya se registró en otro pago."]))
        await first.value
        #expect(model.fieldErrors == ["reference": "Ese folio ya se registró en otro pago."])
        #expect(model.problem == "Ese folio ya se registró en otro pago.", "En efectivo el folio no se ve: va arriba")

        let second = Task { await model.charge() }
        await repository.sales.requested()
        await repository.sales.fail(StaffRejected(message: "Revisa los datos.", fields: ["input.attendees.7.name": "Escribe el nombre."]))
        await second.value
        #expect(model.step == .people)
        #expect(model.problem == "Escribe el nombre.")
    }

    @Test func aSessionTheAPIAsksForIsShownEvenIfNoneIsKnown() async {
        // El evento tiene funciones, pero ninguna en lo que se conoce: la API lo dice al cotizar.
        let fake = FakeStaffRepository(assignments: [CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(.perSession, day: 1)]])
        await fake.setFailure(StaffRejected(message: "Elige una función.", fields: ["input.sessionId": "Elige una función."]))
        let gated = GatedBoxOffice(fake)
        let model = model(repository: gated)
        await model.open()
        await fake.setFailure(nil)
        await model.open()
        #expect(!model.needsSession)
        model.people[0].name = "Karla Ibarra"
        await fake.setFailure(StaffRejected(message: "Elige una función.", fields: ["input.sessionId": "Elige una función."]))
        await model.requestQuote()
        #expect(model.needsSession, "Ahora se sabe que tiene funciones")
        #expect(model.fieldErrors["sessionId"] == "Elige una función.")
        #expect(model.noSessionToSell)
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

    @Test func aPriceThatChangedWhoseNewQuoteFailsShowsNoTotalToCharge() async throws {
        let model = await quoted()
        model.startCharge()
        let charging = Task { await model.charge() }
        await repository.sales.requested()
        await fake.setFailure(AppError(.failed))
        await repository.sales.answer(.refused(.priceChanged(newTotalCents: 80000)))
        await charging.value
        #expect(model.step == .quote, "De vuelta en la cotización")
        #expect(model.quote == nil, "Sin el total de antes")
        model.startCharge()
        #expect(model.step == .quote, "No se puede pasar a cobrar sin total")
        await model.charge()
        #expect(await repository.log.charges.count == 1)
        // Con red otra vez, «Ver el precio nuevo».
        await fake.setFailure(nil)
        await model.requestQuote()
        #expect(model.step == .quote)
        #expect(model.quote?.totalCents == 70000)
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
        #expect(model.pending == nil)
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
        #expect(model.canLeave)
    }

    @Test func losingItWithAChargeWithoutAnswerKeepsTheChargeAndAWayOut() async {
        let model = await unanswered()
        me.value = profile([])
        #expect(model.closedNotice == BoxOfficeText.noPermission)
        #expect(model.pending != nil, "El cobro sin confirmar se sigue viendo")
        #expect(model.canLeave, "Y siempre hay salida")
        // Se puede revisar: el servidor contesta lo de la primera vez.
        let review = Task { await model.review() }
        await repository.sales.requested()
        await repository.sales.answer(soldOutcome())
        await review.value
        #expect(model.pending == nil)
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
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") != .none, "Se queda para su cuenta")
    }

    @Test func theSessionsOfTodayThatArriveWithAnotherSessionAreNotShown() async {
        let gated = GatedBoxOffice(fake, gatesDays: true)
        let model = model(repository: gated)
        let opening = Task { await model.open() }
        await gated.days.requested()
        session.switchAccount()
        await gated.days.answer(scannerAssignment(.perSession))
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
        let model = await quoted(charges: charges(lists: slow))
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
}
