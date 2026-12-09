import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Una lista de espera cuyas respuestas suelta la prueba.
private struct HeldWaitlist: WaitlistRepository {
    let joins = Gate<JoinWaitlistOutcome>()
    let leaves = Gate<WaitlistEntry>()
    let lists = Gate<[WaitlistEntry]>()
    /// Mis entradas sin esperar; `nil`: las suelta la prueba (`lists`).
    var entriesNow: [WaitlistEntry]?

    func entries(eventId: String?) async throws -> [WaitlistEntry] {
        if let entriesNow { return entriesNow }
        return try await lists.wait()
    }

    func join(_ request: JoinWaitlistRequest) async throws -> JoinWaitlistOutcome { try await joins.wait() }
    func leave(entryId: WaitlistEntry.ID) async throws -> WaitlistEntry { try await leaves.wait() }
    func event(id: String) async throws -> WaitlistEvent { WaitlistEvent(event: MyRegistration.samples[0].event) }
}

/// Una hora que la prueba mueve.
private final class TestClock: @unchecked Sendable {
    var now = Sample.now
}

@MainActor
@Suite("Lista de espera: la barra, cada guarda")
struct WaitlistBarGuardTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let clock = TestClock()

    private func bar(
        _ event: Event = fullRetreat,
        waitlist: any WaitlistRepository = FakeTicketsRepository(),
        registrations: any MyRegistrationsRepository = FakeRegistrationRepository(upcoming: [])
    ) -> RegistrationBarViewModel {
        let clock = clock
        return RegistrationBarViewModel(
            event: event,
            registrations: registrations,
            family: FakeRegistrationRepository(),
            session: session,
            changes: changes,
            waitlist: waitlist,
            now: { clock.now }
        )
    }

    @Test func leavingTwiceSendsOneCall() async {
        let held = HeldWaitlist(entriesNow: [entry()])
        let model = bar(waitlist: held)
        await model.load()

        let one = Task { await model.leaveWaitlist() }
        let two = Task { await model.leaveWaitlist() }
        await held.leaves.requested()
        for _ in 0 ..< 50 { await Task.yield() }
        await held.leaves.answer(entry(status: .left))
        await held.leaves.answer(entry(status: .left))
        await one.value
        await two.value

        #expect(changes.version == 1, "Una sola salida")
    }

    @Test func aLeaveThatEndsWithAnotherSessionDoesNothing() async {
        let held = HeldWaitlist(entriesNow: [entry()])
        let model = bar(waitlist: held)
        await model.load()
        let leaving = Task { await model.leaveWaitlist() }
        await held.leaves.requested()
        session.switchAccount()
        await held.leaves.answer(entry(status: .left))
        await leaving.value
        #expect(changes.version == 0)
        #expect(model.waitlistNotice == nil)

        let other = bar(waitlist: held)
        await other.load()
        let failing = Task { await other.leaveWaitlist() }
        await held.leaves.requested()
        session.switchAccount()
        await held.leaves.fail(AppError(.offline))
        await failing.value
        #expect(other.waitlistNotice == nil, "El error de otra sesión no se dice")
    }

    @Test func withARegistrationOrClosedTheListIsNotOffered() async {
        let registered = bar(registrations: FakeRegistrationRepository(upcoming: [registration("r_1", people: ["p_1"])]))
        await registered.load()
        #expect(registered.waitlistState == nil)

        let closed = bar(retreat(registration: RegistrationRules(
            enabled: true, open: false, opensAt: nil, closesAt: nil, capacity: 120, available: 0, maxPartySize: 4, waitlist: true
        )))
        await closed.load()
        #expect(closed.waitlistState == nil)
    }

    @Test func theOfferedPlaceGoesFirstAndTheOtherEntryIsNamed() async {
        let until = Sample.now.addingTimeInterval(3600)
        let event = retreat(registration: rules(available: 0), sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 0),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 0),
        ])
        let model = bar(event, waitlist: FakeTicketsRepository(entries: [
            entry("w_1", sessionId: "se_1"),
            entry("w_2", status: .offered, sessionId: "se_2", partySize: 1, offerExpiresAt: until),
        ]))
        await model.load()

        #expect(model.offer?.entryId == "w_2")
        #expect(model.waitlistState == .offered(
            "Tienes 1 lugar apartado de la función del viernes 18 de diciembre, 8:00 p.m. hasta el sábado 12 de diciembre, 11:00 a.m."
        ))
        #expect(model.otherWaitlistEntries == ["También estás en la lista de espera de la función del viernes 18 de diciembre, 6:00 p.m."])
    }

    @Test func joiningOnlyWhenTheBarOffersIt() async {
        // Con lugar, la barra no ofrece la lista: anotarse no abre nada.
        let model = bar(.retreat)
        await model.load()
        #expect(model.waitlistState == nil)
        model.joinWaitlist()
        #expect(model.sheet == nil)
        #expect(model.joinModel == nil)
    }

    @Test func afterSigningInAlreadyInTheListTheSheetDoesNotOpen() async {
        session.isSignedIn = false
        let model = bar(waitlist: FakeTicketsRepository(entries: [entry()]))
        await model.load()
        model.joinWaitlist()
        #expect(model.sheet == .signIn)

        session.isSignedIn = true
        model.sheet = nil
        await model.load()
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil)
        #expect(model.joinModel == nil)
    }

    @Test func withoutMyEntriesNothingIsOfferedNorFollowed() async {
        let failing = FakeTicketsRepository()
        await failing.setFailure(AppError(.offline))
        let model = bar(waitlist: failing)
        await model.load()
        #expect(model.waitlistState == nil, "No se sabe si ya estoy o si me ofrecieron un lugar")
        model.joinWaitlist()
        #expect(model.joinModel == nil)

        // Lo pidió sin sesión y, al entrar, no se pudieron traer mis entradas: no sigue sola.
        session.isSignedIn = false
        let waiting = bar(waitlist: failing)
        await waiting.load()
        waiting.joinWaitlist()
        session.isSignedIn = true
        waiting.sheet = nil
        await waiting.load()
        waiting.accountReadinessChanged(true)
        #expect(waiting.sheet == nil)
    }

    @Test func joiningByMyselfDropsTheWaitingFollowUp() async {
        session.isSignedIn = false
        let model = bar()
        await model.load()
        model.joinWaitlist()
        session.isSignedIn = true
        model.sheet = nil
        await model.load()

        // Antes de que la cuenta quede lista, se anota por su cuenta y cierra la hoja.
        model.joinWaitlist()
        #expect(model.sheet == .joinWaitlist)
        model.sheet = nil
        model.accountReadinessChanged(true)

        #expect(model.sheet == nil, "Ya no se vuelve a abrir sola")
    }

    @Test func acceptingTheOfferDropsTheWaitingFollowUp() async {
        let until = Sample.now.addingTimeInterval(3600)
        // Con lugares: si la marca de «Registrarme» quedara, se abriría el registro.
        session.isSignedIn = false
        let model = bar(.retreat, waitlist: FakeTicketsRepository(entries: [entry(status: .offered, partySize: 1, offerExpiresAt: until)]))
        await model.load()
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        await model.load()

        model.acceptOffer()
        #expect(model.sheet == .acceptOffer)
        model.sheet = nil
        model.accountReadinessChanged(true)

        #expect(model.sheet == nil)
    }

    @Test func anOfferThatExpiresWithTheBarOpenSaysSoAndReloads() async {
        let until = Sample.now.addingTimeInterval(3600)
        let model = bar(waitlist: FakeTicketsRepository(entries: [entry(status: .offered, partySize: 2, offerExpiresAt: until)]))
        await model.load()
        #expect(model.offerDeadline == until)
        let key = model.reloadKey

        // Antes de la hora, nada.
        model.offerDeadlinePassed()
        #expect(model.waitlistNotice == nil)
        #expect(model.reloadKey == key)

        clock.now = until
        #expect(model.waitlistState == .offerExpired("Venció el lugar que te apartamos de la lista de espera."))
        model.acceptOffer()
        #expect(model.sheet == nil)
        #expect(model.waitlistNotice == "Venció el lugar que te apartamos. Ya pasó a la siguiente familia de la lista.")
        #expect(model.reloadKey != key, "Vuelve a cargar")
    }

    @Test func anEventPaidOnlyAtChurchDoesNotOfferTheList() async {
        let atChurch = PaymentRules(methods: [.cash, .terminal], payLater: PayLaterRules(enabled: false, payBy: nil, deposit: .none))
        let event = retreat(registration: rules(available: 0), payment: atChurch)
        let model = bar(event)
        await model.load()
        #expect(model.waitlistState == nil)
    }

    @Test func joiningFromTheFlowFollowsWhatTheAPIAccepts() async {
        let event = retreat(registration: rules(available: 1), sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 1),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 1),
        ])
        // Con registro y en la lista de otra función: la API lo acepta.
        let model = bar(
            event,
            waitlist: FakeTicketsRepository(entries: [entry("w_2", sessionId: "se_2")]),
            registrations: FakeRegistrationRepository(upcoming: [registration("r_1", people: ["p_1"])])
        )
        await model.load()
        #expect(model.waitlistedSessions == ["se_2"])
        model.joinWaitlist(sessionId: "se_1", partySize: 2)
        #expect(model.sheet == .joinWaitlist)

        // Ya en la lista de esta función: no.
        let already = bar(event, waitlist: FakeTicketsRepository(entries: [entry("w_1", sessionId: "se_1")]))
        await already.load()
        already.joinWaitlist(sessionId: "se_1", partySize: 2)
        #expect(already.sheet == nil)

        // Sin saber mis entradas, sin lista o sin sesión: no.
        let failing = FakeTicketsRepository()
        await failing.setFailure(AppError(.offline))
        let unknown = bar(event, waitlist: failing)
        await unknown.load()
        #expect(unknown.waitlistedSessions == nil)
        unknown.joinWaitlist(sessionId: "se_1", partySize: 2)
        #expect(unknown.sheet == nil)

        let withoutList = bar(retreat(
            registration: RegistrationRules(enabled: true, open: true, opensAt: nil, closesAt: nil, capacity: 120, available: 1, maxPartySize: 4, waitlist: false),
            sessions: event.sessions
        ))
        await withoutList.load()
        withoutList.joinWaitlist(sessionId: "se_1", partySize: 2)
        #expect(withoutList.sheet == nil)

        let signedOut = bar(event)
        await signedOut.load()
        session.isSignedIn = false
        signedOut.joinWaitlist(sessionId: "se_1", partySize: 2)
        #expect(signedOut.sheet == nil)
    }

    @Test func onlyAnOfferedPlaceHasAClock() async {
        let model = bar(waitlist: FakeTicketsRepository(entries: [entry(status: .waiting, offerExpiresAt: Sample.now.addingTimeInterval(60))]))
        await model.load()
        #expect(model.offerDeadline == nil)
    }

    @Test func joiningFromTheFlowAsksForTheWholeGroup() async {
        let event = retreat(registration: rules(available: 2), sessions: [eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 2)])
        let model = bar(event)
        await model.load()

        model.joinWaitlist(sessionId: "se_1", partySize: 4)

        #expect(model.sheet == .joinWaitlist)
        #expect(model.joinModel?.partySize == 4)
        #expect(model.joinModel?.sessionId == "se_1")
        #expect(model.joinModel?.sessionText == "Función del viernes 18 de diciembre, 6:00 p.m.")
    }
}

@MainActor
@Suite("Lista de espera: anotarse, cada guarda")
struct WaitlistJoinGuardTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    @Test func joiningTwiceSendsOneCall() async {
        let held = HeldWaitlist(entriesNow: [])
        var joined = 0
        let model = WaitlistJoinViewModel(event: fullRetreat, repository: held, session: session, changes: changes, now: Sample.now) { _ in joined += 1 }
        let one = Task { await model.join() }
        let two = Task { await model.join() }
        await held.joins.requested()
        for _ in 0 ..< 50 { await Task.yield() }
        await held.joins.answer(.joined(entry()))
        await held.joins.answer(.joined(entry()))
        await one.value
        await two.value
        #expect(joined == 1)
        #expect(changes.version == 1)
    }

    @Test func aJoinThatEndsWithAnotherSessionDoesNothing() async {
        let held = HeldWaitlist(entriesNow: [])
        var joined = 0
        let model = WaitlistJoinViewModel(event: fullRetreat, repository: held, session: session, changes: changes, now: Sample.now) { _ in joined += 1 }
        let joining = Task { await model.join() }
        await held.joins.requested()
        session.switchAccount()
        await held.joins.answer(.joined(entry()))
        await joining.value
        #expect(joined == 0)
        #expect(changes.version == 0)

        let failing = WaitlistJoinViewModel(event: fullRetreat, repository: held, session: session, changes: changes, now: Sample.now) { _ in joined += 1 }
        let failed = Task { await failing.join() }
        await held.joins.requested()
        session.switchAccount()
        await held.joins.fail(AppError(.offline))
        await failed.value
        #expect(failing.problem == nil)
    }

    @Test func notOpenBlocks() async {
        let repository = FakeTicketsRepository()
        await repository.enqueueJoin(.eventNotOpen(message: "El registro cerró"))
        let model = WaitlistJoinViewModel(event: fullRetreat, repository: repository, session: session, changes: changes, now: Sample.now) { _ in }
        await model.join()
        #expect(model.isBlocked)
        #expect(!model.canJoin)
        #expect(model.problem == "El registro cerró.")
    }

    @Test func fromTheFlowOnlyTheChosenSessionAndUpToTheMaximum() {
        let event = retreat(registration: rules(available: 1, maxPartySize: 4), sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 1),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 0),
        ])
        let model = WaitlistJoinViewModel(event: event, repository: FakeTicketsRepository(), session: session, changes: changes, now: Sample.now, sessionId: "se_1", partySize: 9) { _ in }
        #expect(model.sessions.map(\.id) == ["se_1"])
        #expect(model.partySize == 4, "No más que el máximo por registro")
    }

    @Test func aFullEventOffersEverySessionAndOneSessionIsNamed() {
        // Lleno por el cupo del evento, aunque cada función tenga lugar por sí sola.
        let full = retreat(registration: rules(available: 0), sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 10),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 10),
        ])
        let all = WaitlistJoinViewModel(event: full, repository: FakeTicketsRepository(), session: session, changes: changes, now: Sample.now) { _ in }
        #expect(all.sessions.map(\.id) == ["se_1", "se_2"])
        #expect(all.sessionText == nil)

        let oneFull = retreat(registration: rules(available: 5), sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 0),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 10),
        ])
        let one = WaitlistJoinViewModel(event: oneFull, repository: FakeTicketsRepository(), session: session, changes: changes, now: Sample.now) { _ in }
        #expect(one.sessions.map(\.id) == ["se_1"])
        #expect(one.sessionId == "se_1")
        #expect(one.sessionText == "Función del viernes 18 de diciembre, 6:00 p.m.")
    }

    @Test func statusesAndReasonsAreTheAPIsWords() {
        #expect(WaitlistEntry.Status(apiValue: "waiting") == .waiting)
        #expect(WaitlistEntry.Status(apiValue: "offered") == .offered)
        #expect(WaitlistEntry.Status(apiValue: "accepted") == .accepted)
        #expect(WaitlistEntry.Status(apiValue: "expired") == .expired)
        #expect(WaitlistEntry.Status(apiValue: "left") == .left)
        #expect(WaitlistUnavailable(apiValue: "disabled") == .disabled)
        #expect(WaitlistUnavailable(apiValue: "places_available") == .placesAvailable)
        #expect(WaitlistUnavailable(apiValue: "not_waiting") == .notWaiting)
        #expect(WaitlistUnavailable(apiValue: "no_family") == .noFamily)
    }
}

@MainActor
@Suite("Lista de espera: el lugar ofrecido en el registro, cada guarda")
struct WaitlistOfferGuardTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func flow(_ repository: FakeRegistrationRepository, offer: WaitlistOffer?) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: .retreat,
            repository: repository,
            registrations: repository,
            session: session,
            changes: changes,
            offer: offer,
            makeKey: { UUID() },
            now: { Sample.now }
        )
    }

    @Test func tooManyPeopleNeverRaisesTheMaximumOverTheOffer() async {
        let offer = WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 2, expiresAt: Sample.now.addingTimeInterval(3600))
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer)
        await model.loadFamily()
        await model.continueFromPeople()
        await repository.enqueue(.partyTooLarge(maxPartySize: 5))

        await model.confirm()

        #expect(model.problem?.message == "Puedes registrar hasta 5 personas a la vez.")
        #expect(model.maxPartySize == 2, "Los lugares ofrecidos mandan")
    }

    @Test func withACardTheOfferSaysThePlaceDependsOnPaying() async {
        let offer = WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 1, expiresAt: Sample.now.addingTimeInterval(3600))
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = RegistrationFlowViewModel(
            event: .retreat,
            repository: repository,
            registrations: repository,
            session: session,
            changes: changes,
            checkout: CardCheckout(registrations: repository, sheet: PreviewCardSheet(), session: session, submitted: SubmittedCardPayments(),
                                   sleep: { _ in }, now: { Sample.now }),
            offer: offer,
            makeKey: { UUID() },
            now: { Sample.now }
        )
        await model.loadFamily()
        await model.continueFromPeople()
        #expect(model.offerNote == "Tienes 1 lugar apartado de la lista de espera hasta el sábado 12 de diciembre, 11:00 a.m.")
        #expect(model.offerPaymentNote == nil, "Sin tarjeta, no")
        model.selectPayment(.card)
        #expect(model.payment == .card)
        // En el resumen, donde se elige el pago.
        #expect(model.step == .summary)
        #expect(model.offerPaymentNote == "Termina el pago antes de que venza el apartado: si vence, el lugar pasa a la siguiente familia.")
    }

    /// El evento del retiro, como lo da la API al volver a leerlo: en pie, o cancelado por la iglesia.
    private func retreat(cancelled: Bool = false) -> FakeTicketsRepository {
        let event = Event.retreat
        return FakeTicketsRepository(events: [
            RegisteredEvent(id: event.id, title: event.card.title, startsOn: event.card.startsOn, endsOn: event.card.endsOn, cancelled: cancelled),
        ])
    }

    private func offerFlow(
        _ repository: FakeRegistrationRepository, waitlist: FakeTicketsRepository, event: Event = .retreat, sessionId: String? = nil
    ) -> RegistrationFlowViewModel {
        let offer = WaitlistOffer(entryId: "w_1", sessionId: sessionId, partySize: 1, expiresAt: Sample.now.addingTimeInterval(3600))
        return RegistrationFlowViewModel(
            event: event,
            repository: repository,
            registrations: repository,
            session: session,
            changes: changes,
            checkout: CardCheckout(registrations: repository, sheet: PreviewCardSheet(results: [.canceled]), session: session,
                                   submitted: SubmittedCardPayments(), sleep: { _ in }, now: { Sample.now }),
            offer: offer,
            waitlist: waitlist,
            makeKey: { UUID() },
            now: { Sample.now }
        )
    }

    @Test func whenTheCardHoldOfAnOfferOfACancelledEventIsRefusedItSaysWhatTheAPISays() async {
        // `HoldExpired` también llega si la iglesia canceló el evento (o la función): no «venció el apartado».
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = offerFlow(repository, waitlist: retreat(cancelled: true))
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()

        let message = "El evento se canceló: este registro ya no se paga. Lo que hayas pagado se te devuelve completo."
        await repository.enqueuePay(.holdExpired(message: message))
        await model.payAgain()

        #expect(model.checkoutState == .ended(message: message))
        #expect(!model.canPayAgain, "No se ofrece pagar otra vez")
        #expect(!model.canStartOver)
    }

    @Test func whenTheCardHoldOfAnOfferOfACancelledSessionIsRefusedItSaysWhatTheAPISays() async {
        // El evento sigue en pie, pero la iglesia canceló la función del lugar ofrecido: al volver a leerlo, lo público
        // ya no la trae. No «pasó a la siguiente familia»: se dice lo que dice la API.
        let event = RegistrationFeatureTests.retreat(sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 0),
            eventSession("se_2", at: "2026-12-19T02:00:00Z"),
        ])
        let card = Event.retreat.card
        let waitlist = FakeTicketsRepository(
            events: [RegisteredEvent(id: card.id, title: card.title, startsOn: card.startsOn, endsOn: card.endsOn, cancelled: false)],
            sessionStarts: ["se_2": Sample.date("2026-12-19T02:00:00Z")]
        )
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = offerFlow(repository, waitlist: waitlist, event: event, sessionId: "se_1")
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()
        #expect(model.hold?.sessionId == "se_1")

        let message = "La función se canceló: este registro ya no se paga. Lo que hayas pagado se te devuelve completo."
        await repository.enqueuePay(.holdExpired(message: message))
        await model.payAgain()

        #expect(model.checkoutState == .ended(message: message))
        #expect(await waitlist.eventRequests == [card.id], "Volvió a leer el evento")
        #expect(!model.canPayAgain)
        #expect(!model.canStartOver)
    }

    @Test func whenTheCardHoldOfAnOfferExpiresItCannotStartOverWithIt() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = offerFlow(repository, waitlist: retreat())
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()

        await repository.enqueuePay(.holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        await model.payAgain()

        #expect(model.checkoutState == .ended(message: RegistrationFlowViewModel.offerLost))
        #expect(!model.canStartOver, "La API ya dio por usado el lugar de la lista")
        await model.startOver()
        #expect(model.checkoutState == .ended(message: RegistrationFlowViewModel.offerLost))
    }

    @Test func withAnOfferJoiningTheListIsNotOffered() async {
        let offer = WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 1, expiresAt: Sample.now.addingTimeInterval(3600))
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer)
        await model.loadFamily()
        await model.continueFromPeople()
        await repository.enqueue(.eventFull(waitlistAvailable: true))

        await model.confirm()

        #expect(model.problem?.actions == [])
        #expect(model.problem?.message == "Ya no quedan lugares para este evento.")
    }

    @Test func withAnOfferThereIsNoOtherSessionToChoose() async {
        let offer = WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 2, expiresAt: Sample.now.addingTimeInterval(3600))
        let model = flow(FakeRegistrationRepository(), offer: offer)
        #expect(model.canStartOver == false)
        #expect(!(model.everyoneHasPlaceText ?? "").contains("Puedes elegir otra"))
    }
}

@MainActor
@Suite("Lista de espera: «Mis eventos», cada guarda")
struct WaitlistMyEventsGuardTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    @Test func anOlderAnswerDoesNotReplaceTheNewOne() async {
        let held = HeldWaitlist()
        let model = MyEventsViewModel(repository: FakeRegistrationRepository(), waitlist: held, session: session, changes: changes, now: { Sample.now })

        let first = Task { await model.load() }
        await held.lists.requested()
        changes.record()
        let second = Task { await model.load() }
        await held.lists.requested(2)
        await held.lists.answerNewest([entry("w_new")])
        await second.value
        await held.lists.answer([entry("w_old")])
        await first.value

        #expect(model.waitlistRows.map(\.id) == ["w_new"])
    }

    @Test func theRowNamesItsSession() async {
        let waitlist = FakeTicketsRepository(
            entries: [entry("w_1", sessionId: "se_1", eventId: MyRegistration.samples[0].event.id), entry("w_2", sessionId: "se_2", eventId: MyRegistration.samples[0].event.id)],
            sessionStarts: ["se_1": Sample.date("2026-12-19T00:00:00Z"), "se_2": Sample.date("2026-12-20T00:00:00Z")]
        )
        let model = MyEventsViewModel(repository: FakeRegistrationRepository(), waitlist: waitlist, session: session, changes: changes, now: { Sample.now })
        await model.load()
        #expect(model.waitlistRows.map(\.session) == [
            "Función del viernes 18 de diciembre, 6:00 p.m.",
            "Función del sábado 19 de diciembre, 6:00 p.m.",
        ])
    }

    @Test func aPlaceWhoseEventDidNotArriveIsStillShown() async {
        let until = Sample.now.addingTimeInterval(3600)
        let waitlist = FakeTicketsRepository(
            entries: [entry("w_1", status: .offered, partySize: 1, offerExpiresAt: until, eventId: "ev_desconocido")],
            events: []
        )
        let model = MyEventsViewModel(repository: FakeRegistrationRepository(), waitlist: waitlist, session: session, changes: changes, now: { Sample.now })

        await model.load()

        #expect(model.waitlistRows.map(\.title) == ["Evento con lista de espera"])
        #expect(model.waitlistRows.first?.detail == "Tienes 1 lugar apartado hasta el sábado 12 de diciembre, 11:00 a.m.")
        #expect(model.waitlistRows.first?.day == nil)
    }
}
