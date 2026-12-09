import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Una entrada de mi familia en la lista de espera del congreso.
func entry(
    _ id: String = "w_1",
    status: WaitlistEntry.Status = .waiting,
    sessionId: String? = nil,
    partySize: Int = 2,
    position: Int? = 3,
    offerExpiresAt: Date? = nil,
    eventId: String = Event.retreat.id
) -> WaitlistEntry {
    WaitlistEntry(
        id: id,
        eventId: eventId,
        sessionId: sessionId,
        partySize: partySize,
        status: status,
        position: status == .waiting ? position : nil,
        offerExpiresAt: offerExpiresAt
    )
}

/// El congreso, ya sin lugares, con lista de espera.
let fullRetreat = retreat(registration: rules(available: 0))

@MainActor
@Suite("Lista de espera: la barra")
struct WaitlistBarTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let clock = Clock()

    final class Clock: @unchecked Sendable {
        var now = Sample.now
    }

    private func bar(_ event: Event = fullRetreat, waitlist: FakeTicketsRepository = FakeTicketsRepository(), enabled: Bool = true) -> RegistrationBarViewModel {
        let clock = clock
        return RegistrationBarViewModel(
            event: event,
            registrations: FakeRegistrationRepository(upcoming: []),
            family: FakeRegistrationRepository(),
            session: session,
            changes: changes,
            waitlist: waitlist,
            isEnabled: { enabled },
            now: { clock.now }
        )
    }

    @Test func aFullEventOffersTheWaitlist() async {
        let model = bar()
        await model.load()
        #expect(model.status == .full)
        #expect(model.waitlistState == .canJoin)

        // Con lugar, no.
        let open = bar(.retreat)
        await open.load()
        #expect(open.waitlistState == nil)

        // Sin lista de espera, no.
        let without = bar(retreat(registration: RegistrationRules(
            enabled: true, open: true, opensAt: nil, closesAt: nil, capacity: 120, available: 0, maxPartySize: 4, waitlist: false
        )))
        await without.load()
        #expect(without.waitlistState == nil)

        // Con el registro apagado en la configuración remota, nada.
        let off = bar(enabled: false)
        await off.load()
        #expect(off.waitlistState == nil)
    }

    @Test func aFullSessionAlsoOffersIt() async {
        let model = bar(retreat(sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 10),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 0),
        ]))
        await model.load()
        #expect(model.status == .open, "Todavía hay lugar en otra función")
        #expect(model.waitlistState == .canJoin)

        model.joinWaitlist()
        #expect(model.joinModel?.sessions.map(\.id) == ["se_2"], "Solo las funciones llenas")
        #expect(model.joinModel?.sessionId == "se_2", "Si es una, ya está elegida")
    }

    @Test func joiningPutsMeInTheQueue() async throws {
        let repository = FakeTicketsRepository()
        let model = bar(waitlist: repository)
        await model.load()

        model.joinWaitlist()
        #expect(model.sheet == .joinWaitlist)
        let join = try #require(model.joinModel)
        join.setPartySize(3)
        await join.join()

        #expect(await repository.joinRequests == [JoinWaitlistRequest(eventId: Event.retreat.id, sessionId: nil, partySize: 3)])
        #expect(model.sheet == nil)
        #expect(model.waitlistState == .waiting("Estás en la lista de espera · vas en el lugar 1"))
        #expect(changes.version == 1)
    }

    @Test func joiningWithoutASessionSignsInFirst() async {
        session.isSignedIn = false
        let model = bar()
        await model.load()
        #expect(model.waitlistState == .canJoin)

        model.joinWaitlist()
        #expect(model.sheet == .signIn)
        #expect(model.joinModel == nil)

        session.isSignedIn = true
        model.sheet = nil
        await model.load()
        model.accountReadinessChanged(true)

        #expect(model.sheet == .joinWaitlist, "Al quedar lista la cuenta, sigue a la lista de espera")
    }

    @Test func anOfferedPlaceCanBeAcceptedUntilItExpires() async {
        let until = Sample.now.addingTimeInterval(3 * 3600)
        let repository = FakeTicketsRepository(entries: [entry(status: .offered, partySize: 2, offerExpiresAt: until)])
        let model = bar(waitlist: repository)
        await model.load()

        #expect(model.waitlistState == .offered("Tienes 2 lugares apartados hasta el sábado 12 de diciembre, 1:00 p.m."))
        #expect(model.offer == WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 2, expiresAt: until))
        model.acceptOffer()
        #expect(model.sheet == .acceptOffer)
        model.sheet = nil

        clock.now = until
        #expect(model.waitlistState == .offerExpired("Venció el lugar que te apartamos de la lista de espera."))
        #expect(model.offer == nil)
        model.acceptOffer()
        #expect(model.sheet == nil, "Una oferta vencida ya no abre el registro")
    }

    @Test func leavingTheListReleasesThePlace() async {
        let repository = FakeTicketsRepository(entries: [entry()])
        let model = bar(waitlist: repository)
        await model.load()
        #expect(model.waitlistState == .waiting("Estás en la lista de espera · vas en el lugar 3"))

        await model.leaveWaitlist()

        #expect(await repository.leaveRequests == ["w_1"])
        #expect(model.waitlistState == .canJoin)
        #expect(changes.version == 1)
    }

    @Test func aLeaveThatFailsSaysSo() async {
        let repository = FakeTicketsRepository(entries: [entry()])
        let model = bar(waitlist: repository)
        await model.load()
        await repository.setFailure(AppError(.offline))

        await model.leaveWaitlist()

        #expect(model.waitlistNotice == "No pudimos sacarte de la lista. \(AppError(.offline).message)")
        #expect(model.waitlistState != .canJoin)
        #expect(changes.version == 0)
    }

    @Test func theEntriesOfAnotherSessionAreNotShown() async {
        let model = bar(waitlist: FakeTicketsRepository(entries: [entry()]))
        await model.load()
        session.switchAccount()
        #expect(model.waitlistState == nil, "La entrada de la cuenta anterior ya no se ve, y las de esta todavía no se saben")
        await model.load()
        #expect(model.waitlistState == .waiting("Estás en la lista de espera · vas en el lugar 3"), "Las de esta cuenta, ya cargadas")
    }
}

@MainActor
@Suite("Lista de espera: anotarse")
struct WaitlistJoinTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func join(_ repository: FakeTicketsRepository, event: Event = fullRetreat, joined: @escaping @MainActor (WaitlistEntry?) -> Void = { _ in }) -> WaitlistJoinViewModel {
        WaitlistJoinViewModel(event: event, repository: repository, session: session, changes: changes, now: Sample.now, joined: joined)
    }

    @Test func thePartySizeGoesUpToTheMaximum() {
        let model = join(FakeTicketsRepository())
        #expect(model.maxPartySize == 4)
        model.setPartySize(9)
        #expect(model.partySize == 4)
        model.setPartySize(0)
        #expect(model.partySize == 1)
        #expect(model.partySizeText == "Para 1 persona")
    }

    @Test func everyAnswerHasItsText() async {
        let repository = FakeTicketsRepository()
        var joined: [WaitlistEntry?] = []
        let model = join(repository) { joined.append($0) }

        await repository.enqueueJoin(.alreadyOnWaitlist(entryId: "w_9"))
        await model.join()
        #expect(joined.count == 1 && joined[0] == nil, "Ya estaba: se cierra y la barra lo dice")
        #expect(changes.version == 1)

        await repository.enqueueJoin(.partyTooLarge(maxPartySize: 2))
        model.setPartySize(4)
        await model.join()
        #expect(model.problem == "Puedes pedir hasta 2 lugares.")
        #expect(model.maxPartySize == 2 && model.partySize == 2)

        await repository.enqueueJoin(.notAvailable(.placesAvailable, message: "Todavía hay lugares: regístrate directamente."))
        await model.join()
        #expect(model.problem == "Todavía hay lugares para tu grupo: regístrate directamente.")
        #expect(model.isBlocked)
        #expect(!model.canJoin)

        let others: [(JoinWaitlistOutcome, String)] = [
            (.notAvailable(.disabled, message: ""), "Este evento no tiene lista de espera."),
            (.notAvailable(.notWaiting, message: ""), "Esa entrada ya no está en la lista de espera."),
            (.notAvailable(.unknown, message: "Otra razón"), "Otra razón."),
            (.eventNotOpen(message: "Esa función ya empezó."), "Esa función ya empezó."),
        ]
        for (outcome, text) in others {
            let fresh = join(repository)
            await repository.enqueueJoin(outcome)
            await fresh.join()
            #expect(fresh.problem == text)
        }

        let failing = join(repository)
        await repository.setFailure(AppError(.offline))
        await failing.join()
        #expect(failing.problem == "No pudimos anotarte. \(AppError(.offline).message)")
        #expect(changes.version == 1, "Solo «ya estaba» y anotarse avisan el cambio")
    }

    @Test func withoutAFamilyItSaysWhatToDo() async {
        // `joinWaitlist` de una cuenta sin familia: antes un `not_found` genérico, ahora `WaitlistNotAvailable` con
        // `no_family` (y el texto de la API, que la app no usa: tiene el suyo).
        let repository = FakeTicketsRepository()
        let model = join(repository)
        await repository.enqueueJoin(.notAvailable(
            .noFamily,
            message: "Tu cuenta no tiene familia, y la lista de espera es por familia. Pide ayuda a la iglesia para arreglarla."
        ))

        await model.join()

        #expect(model.problem == "La lista de espera es por familia y tu cuenta todavía no tiene una. Pide ayuda en la iglesia para darla de alta.")
        #expect(model.isBlocked, "Reintentar no cambia nada")
        #expect(!model.canJoin)
        #expect(changes.version == 0)
    }

    @Test func anEventWithSessionsNeedsOne() async {
        let event = retreat(registration: rules(available: 0), sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 0),
            eventSession("se_2", at: "2026-12-19T02:00:00Z", available: 0),
        ])
        let repository = FakeTicketsRepository()
        let model = join(repository, event: event)
        #expect(model.sessionId == nil)
        #expect(!model.canJoin)
        await model.join()
        #expect(await repository.joinRequests.isEmpty)

        model.selectSession("se_2")
        await model.join()
        #expect(await repository.joinRequests.map(\.sessionId) == ["se_2"])
    }

    @Test func anAnswerFromAnotherSessionIsNotShown() async {
        let repository = FakeTicketsRepository()
        var joined = 0
        let model = join(repository) { _ in joined += 1 }
        session.switchAccount()
        await model.join()
        #expect(await repository.joinRequests.isEmpty, "Con otra sesión ya no se pide")
        #expect(joined == 0)
    }
}

@MainActor
@Suite("Lista de espera: aceptar el lugar ofrecido")
struct WaitlistOfferTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let offer = WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 1, expiresAt: Sample.now.addingTimeInterval(3600))

    private func flow(_ repository: FakeRegistrationRepository, event: Event = .retreat, offer: WaitlistOffer?) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: event,
            repository: repository,
            registrations: repository,
            session: session,
            changes: changes,
            offer: offer,
            makeKey: { UUID() },
            now: { Sample.now }
        )
    }

    @Test func acceptingSendsTheEntryAndRespectsThePlaces() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer)
        #expect(model.step == .people)
        #expect(model.maxPartySize == 1)
        #expect(model.offerNote == "Tienes 1 lugar apartado de la lista de espera hasta el sábado 12 de diciembre, 11:00 a.m.")
        await model.loadFamily()

        model.toggle("p_2")
        #expect(model.selected == ["p_1"], "No caben más personas que lugares ofrecidos")
        await model.continueFromPeople()
        await model.confirm()

        let sent = try #require(await repository.registerRequests.first)
        #expect(sent.request.waitlistEntryId == "w_1")
        #expect(model.step == .done)
    }

    @Test func theSessionIsTheOneOfTheOffer() async throws {
        let event = retreat(sessions: [
            eventSession("se_1", at: "2026-12-19T00:00:00Z", available: 0),
            eventSession("se_2", at: "2026-12-19T02:00:00Z"),
        ])
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, event: event, offer: WaitlistOffer(entryId: "w_1", sessionId: "se_1", partySize: 2, expiresAt: Sample.now.addingTimeInterval(3600)))
        #expect(model.step == .people)
        #expect(model.sessionId == "se_1")
        #expect(!model.canGoBack, "La función no se elige")
        model.selectSession("se_2")
        #expect(model.sessionId == "se_1")

        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()
        #expect(try #require(await repository.registerRequests.first).request.quote.sessionId == "se_1")
    }

    @Test func anExpiredOfferSaysSoAndStops() async {
        let repository = FakeRegistrationRepository(upcoming: [])
        await repository.enqueue(.holdExpired)
        let model = flow(repository, offer: offer)
        await model.loadFamily()
        await model.continueFromPeople()

        await model.confirm()

        #expect(model.problem?.message == "Venció el lugar que te apartamos de la lista de espera. Ya pasó a la siguiente familia.")
        #expect(model.isBlocked)
        #expect(!model.canConfirm)
        #expect(changes.version == 1, "Mi lugar en la lista cambió")
    }

    @Test func withoutAnOfferNothingChanges() async throws {
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: nil)
        #expect(model.maxPartySize == 4)
        #expect(model.offerNote == nil)
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()
        #expect(try #require(await repository.registerRequests.first).request.waitlistEntryId == nil)

        let again = FakeRegistrationRepository(upcoming: [])
        await again.enqueue(.holdExpired)
        let other = flow(again, offer: nil)
        await other.loadFamily()
        await other.continueFromPeople()
        await other.confirm()
        #expect(other.problem?.message == "Se venció el lugar que tenías apartado. Vuelve a intentarlo.")
        #expect(!other.isBlocked)
    }
}

@MainActor
@Suite("Lista de espera: «Mis eventos»")
struct WaitlistMyEventsTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    @Test func myPlacesInListsAreShownWithTheirEvent() async {
        let until = Sample.now.addingTimeInterval(3600)
        let waitlist = FakeTicketsRepository(entries: [
            entry("w_1", eventId: MyRegistration.samples[0].event.id),
            entry("w_2", status: .offered, partySize: 1, offerExpiresAt: until, eventId: MyRegistration.samples[1].event.id),
        ])
        let model = MyEventsViewModel(
            repository: FakeRegistrationRepository(),
            waitlist: waitlist,
            session: session,
            changes: changes,
            now: { Sample.now }
        )

        await model.load()

        #expect(model.waitlistRows.map(\.title) == ["Retiro de jóvenes", "Congreso de mujeres"])
        #expect(model.waitlistRows.map(\.detail) == [
            "Lista de espera · vas en el lugar 3",
            "Tienes 1 lugar apartado hasta el sábado 12 de diciembre, 11:00 a.m.",
        ])
        #expect(model.waitlistRows[1].detail(at: until) == "Venció el lugar que te apartamos")

        model.scope = .past
        #expect(model.waitlistRows.isEmpty, "Solo con los próximos")
        model.scope = .upcoming

        session.switchAccount()
        #expect(model.waitlistRows.isEmpty, "Lo de otra sesión no se ve")
    }

    @Test func withRegistrationOffThereAreNoLists() async {
        final class Flag: @unchecked Sendable {
            var on = false
        }
        let flag = Flag()
        let model = MyEventsViewModel(
            repository: FakeRegistrationRepository(),
            waitlist: FakeTicketsRepository(entries: [entry()]),
            session: session,
            changes: changes,
            isWaitlistEnabled: { flag.on },
            now: { Sample.now }
        )
        await model.load()
        #expect(model.waitlistRows.isEmpty)
        #expect(model.state.value?.count == 2, "Los registros sí")

        // Encendido, se ven; si la configuración lo apaga después, dejan de verse sin volver a cargar.
        flag.on = true
        await model.load()
        #expect(model.waitlistRows.count == 1)
        flag.on = false
        #expect(model.waitlistRows.isEmpty)
    }

    @Test func aListThatFailsDoesNotBreakMyEvents() async {
        let model = MyEventsViewModel(
            repository: FakeRegistrationRepository(),
            waitlist: FakeTicketsRepository(entries: [entry()], failing: true),
            session: session,
            changes: changes,
            now: { Sample.now }
        )
        await model.load()
        #expect(model.waitlistRows.isEmpty)
        #expect(model.state.value?.count == 2)
    }
}
