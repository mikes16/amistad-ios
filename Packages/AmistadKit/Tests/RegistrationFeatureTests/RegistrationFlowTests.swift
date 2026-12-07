import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// El registro con respuestas que suelta la prueba.
private struct HeldRegistration: RegistrationRepository {
    let members = Gate<[FamilyMember]>()
    let quotes = Gate<RegistrationQuote>()
    let outcomes = Gate<RegistrationOutcome>()

    func family() async throws -> [FamilyMember] {
        try await members.wait()
    }

    func quote(_ request: QuoteRequest) async throws -> RegistrationQuote {
        try await quotes.wait()
    }

    func register(_ request: RegistrationRequest, idempotencyKey: UUID) async throws -> RegistrationOutcome {
        try await outcomes.wait()
    }
}

/// Mis registros, que contesta la prueba.
private struct HeldPlaces: MyRegistrationsRepository {
    let lists = Gate<[MyRegistration]>()

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await lists.wait()
    }

    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        throw AppError(.failed)
    }

    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        throw AppError(.failed)
    }

    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        throw AppError(.failed)
    }

    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        throw AppError(.failed)
    }
}

/// Sin registros míos: nadie de la familia tiene lugar todavía.
private func fresh(
    _ pricing: FakeRegistrationRepository.Pricing = .retreat,
    family: [FamilyMember] = FamilyMember.samples
) -> FakeRegistrationRepository {
    FakeRegistrationRepository(family: family, pricing: pricing, upcoming: [])
}

@MainActor
@Suite("Registro: registrarse")
struct RegistrationFlowTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let keys = Keys()

    private func flow(
        _ event: Event = .retreat,
        repository: any RegistrationRepository,
        registrations: (any MyRegistrationsRepository)? = nil,
        sheet: PreviewCardSheet? = nil,
        waitlisted: Set<String?>? = []
    ) -> RegistrationFlowViewModel {
        // Mis registros: los del mismo falso, para que registrarse los cambie como en la API.
        let mine: any MyRegistrationsRepository
        if let registrations {
            mine = registrations
        } else if let fake = repository as? FakeRegistrationRepository {
            mine = fake
        } else {
            mine = fresh()
        }
        return RegistrationFlowViewModel(
            event: event,
            repository: repository,
            registrations: mine,
            session: session,
            changes: changes,
            checkout: sheet.map {
                CardCheckout(registrations: mine, sheet: $0, session: session, submitted: SubmittedCardPayments(),
                             sleep: { _ in }, now: { Sample.now })
            },
            waitlisted: waitlisted,
            makeKey: keys.make,
            now: { Sample.now }
        )
    }

    /// Hasta el resumen, con las personas que se elijan además de mí.
    private func summary(
        _ event: Event = .retreat,
        repository: FakeRegistrationRepository,
        adding others: [String] = ["p_2"],
        sheet: PreviewCardSheet? = nil,
        waitlisted: Set<String?>? = []
    ) async -> RegistrationFlowViewModel {
        let model = flow(event, repository: repository, sheet: sheet, waitlisted: waitlisted)
        if model.step == .session, let first = model.sessions.first(where: \.isAvailable) {
            model.selectSession(first.id)
            model.continueFromSession()
        }
        await model.loadFamily()
        others.forEach(model.toggle)
        await model.continueFromPeople()
        return model
    }

    // MARK: - Función y personas

    @Test func withSessionsTheFirstStepIsTheSession() {
        let model = flow(.play, repository: fresh(.free))
        #expect(model.step == .session)
        #expect(model.sessions.map(\.id) == ["se_1", "se_2"])
        #expect(model.sessions.map(\.isAvailable) == [true, false])
        #expect(model.sessions.map(\.tag) == [nil, "Lleno"])
        #expect(model.sessions.first?.title == "Sábado 19 de diciembre, 6:00 p.m.")
        #expect(model.sessions.first?.subtitle == "Auditorio A")
        #expect(model.noSessionsText == nil)
        #expect(!model.canContinueFromSession)

        model.selectSession("se_2")
        #expect(model.sessionId == nil, "Llena: no se puede elegir")
        model.selectSession("se_1")
        model.continueFromSession()
        #expect(model.step == .people)
        #expect(model.canGoBack)
        model.back()
        #expect(model.step == .session)
        #expect(model.sessionId == "se_1")
    }

    @Test func withoutUpcomingSessionsItSaysSo() {
        let past = [eventSession("se_0", at: "2026-12-01T00:00:00Z")]
        let model = flow(retreat(sessions: past), repository: fresh())
        #expect(model.step == .session)
        #expect(model.sessions.isEmpty)
        #expect(model.noSessionsText == "Este evento ya no tiene funciones próximas a las que registrarse.")
        #expect(!model.canContinueFromSession)
    }

    @Test func withoutSessionsItStartsWithThePeople() {
        let model = flow(repository: fresh())
        #expect(model.step == .people)
        #expect(!model.canGoBack)
        #expect(model.peopleNote == "Hasta 4 personas por registro")
    }

    @Test func iGoFirstAndTheMaxIsRespected() async {
        let model = flow(retreat(registration: rules(maxPartySize: 2)), repository: fresh())
        await model.loadFamily()

        #expect(model.people.map(\.detail) == ["Tú", "Cónyuge", "Hijo o hija"])
        #expect(model.selected == ["p_1"], "Voy yo, de entrada")
        model.toggle("p_3")
        #expect(model.selected == ["p_1", "p_3"])
        #expect(!model.canSelect("p_2"))
        model.toggle("p_2")
        #expect(model.selected == ["p_1", "p_3"], "Ya no cabe")
        model.toggle("p_1")
        model.toggle("p_2")
        #expect(model.selected == ["p_2", "p_3"], "En el orden de la familia")
        model.toggle("p_2")
        model.toggle("p_3")
        #expect(!model.canContinueFromPeople)
    }

    @Test func withoutFamilyThereIsNobodyToRegister() async {
        let model = flow(repository: fresh(family: []))
        await model.loadFamily()
        #expect(model.family == .empty)
        #expect(!model.canContinueFromPeople)
    }

    @Test func withoutMyRegistrationsTheListFails() async {
        let model = flow(repository: fresh(), registrations: FakeRegistrationRepository(failing: true))
        await model.loadFamily()
        #expect(model.family == .failed(AppError(.offline)), "Sin saber quién ya tiene lugar no se ofrece la lista")
    }

    // MARK: - Quién ya tiene lugar

    @Test func whoAlreadyHasAPlaceCannotBeChosen() async throws {
        let repository = FakeRegistrationRepository(upcoming: [registration("r_1", people: ["p_1", "p_2"])])
        let model = flow(repository: repository)
        await model.loadFamily()

        #expect(model.people.map(\.detail) == ["Ya tiene lugar", "Ya tiene lugar", "Hijo o hija"])
        #expect(model.people.map(\.hasPlace) == [true, true, false])
        #expect(model.people.map(\.isSelectable) == [false, false, true])
        #expect(model.selected.isEmpty, "No me elige si ya tengo lugar")
        model.toggle("p_1")
        #expect(model.selected.isEmpty)
        #expect(!model.everyoneHasPlace)

        model.toggle("p_3")
        await model.continueFromPeople()
        await model.confirm()

        let sent = try #require(await repository.registerRequests.first)
        #expect(sent.request.quote.personIds == ["p_3"])
        #expect(model.step == .done)
    }

    @Test func onlyAnActivePlaceInThisEventCounts() async {
        let otherEvent = MyRegistration(
            id: "r_2", status: .confirmed, balanceDue: 0, event: MyRegistration.samples[1].event, tickets: [],
            attendees: [MyRegistration.Attendee(personId: "p_1", isActive: true)]
        )
        let repository = FakeRegistrationRepository(upcoming: [registration("r_1", people: [], inactive: ["p_2"]), otherEvent])
        let model = flow(repository: repository)
        await model.loadFamily()

        #expect(model.people.map(\.hasPlace) == [false, false, false])
        #expect(model.selected == ["p_1"])
    }

    @Test func whenEveryoneHasAPlaceItSaysSo() async {
        let repository = FakeRegistrationRepository(upcoming: [registration("r_1", people: ["p_1", "p_2", "p_3"])])
        let model = flow(repository: repository)
        await model.loadFamily()

        #expect(model.everyoneHasPlace)
        #expect(model.everyoneHasPlaceText == "Todos en tu familia ya tienen lugar en este evento.")
        #expect(model.selected.isEmpty)
        #expect(!model.canContinueFromPeople)
    }

    @Test func eachSessionHasItsOwnPlaces() async {
        let sessions = [eventSession("se_1", at: "2026-12-20T00:00:00Z"), eventSession("se_2", at: "2026-12-21T00:00:00Z")]
        let repository = FakeRegistrationRepository(upcoming: [registration("r_1", sessionId: "se_1", people: ["p_1", "p_2", "p_3"])])
        let model = flow(retreat(sessions: sessions), repository: repository)
        await model.loadFamily()

        model.selectSession("se_1")
        model.continueFromSession()
        #expect(model.everyoneHasPlaceText == "Todos en tu familia ya tienen lugar en esta función. Puedes elegir otra.")
        #expect(model.selected.isEmpty)

        model.back()
        model.selectSession("se_2")
        model.continueFromSession()
        #expect(model.people.map(\.hasPlace) == [false, false, false])
        model.toggle("p_2")
        #expect(model.selected == ["p_2"])

        // De regreso a la función donde ya tiene lugar, se quita de lo elegido.
        model.back()
        model.selectSession("se_1")
        model.continueFromSession()
        #expect(model.selected.isEmpty)
    }

    @Test func aPlaceTakenMeanwhileIsMarked() async throws {
        // Abro el registro; mientras, alguien de la familia registra a Luis desde otro teléfono.
        let repository = fresh()
        let model = flow(repository: repository)
        await model.loadFamily()
        let meanwhile = flow(repository: repository)
        await meanwhile.loadFamily()
        meanwhile.toggle("p_1")
        meanwhile.toggle("p_2")
        await meanwhile.continueFromPeople()
        await meanwhile.confirm()
        #expect(meanwhile.step == .done)
        #expect(changes.version == 1)

        model.toggle("p_2")
        await model.continueFromPeople()
        await model.confirm()

        // La API contesta que Luis ya tiene lugar, y en qué registro.
        let registrationId = try #require(meanwhile.result?.registrationId)
        #expect(model.problem == .init(
            message: "Luis Pérez ya tiene lugar en este evento.",
            actions: [.changePeople, .openRegistration(registrationId)]
        ))
        #expect(model.selected == ["p_1"], "Luis queda fuera de lo elegido")
        #expect(!model.canConfirm, "Lo cotizado era para otras personas")
        #expect(changes.version == 2, "Mis registros cambiaron: lo que los muestra vuelve a cargar")

        model.changePeople()
        #expect(model.people.first { $0.id == "p_2" }?.detail == "Ya tiene lugar")
        #expect(!model.canSelect("p_2"))
        await model.continueFromPeople()
        await model.confirm()
        #expect(model.step == .done)
        #expect(await repository.registerRequests.map(\.request.quote.personIds) == [["p_2"], ["p_1", "p_2"], ["p_1"]])
    }

    @Test func alreadyRegisteredWithoutThePersonMarksWhoHasAPlace() async throws {
        // La API no dice quién (choque de índice); mis registros, al volver a pedirlos, sí.
        let repository = fresh()
        let places = fresh()
        await repository.enqueue(.alreadyRegistered(personId: nil, registrationId: "r_9"))
        let model = flow(repository: repository, registrations: places)
        await model.loadFamily()
        model.toggle("p_2")
        await model.continueFromPeople()
        _ = try await places.register(
            RegistrationRequest(quote: QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_2"]), expectedTotal: 25000,
                                payment: .payLater(.cash)),
            idempotencyKey: UUID()
        )

        await model.confirm()

        #expect(model.step == .people, "Regresa a elegir")
        #expect(model.problem == .init(
            message: "Alguien de los que elegiste ya tiene lugar en este evento. Revisa quién va.",
            actions: [.openRegistration("r_9")]
        ))
        #expect(model.people.first { $0.id == "p_2" }?.detail == "Ya tiene lugar")
        #expect(model.selected == ["p_1"])
        #expect(model.canContinueFromPeople)
        #expect(changes.version == 1)
    }

    @Test func alreadyRegisteredWithoutThePersonDoesNotSendTheSameAgain() async {
        let repository = fresh()
        await repository.enqueue(.alreadyRegistered(personId: nil, registrationId: nil))
        let model = await summary(repository: repository)

        await model.confirm()

        #expect(model.problem == .init(message: "Alguien de los que elegiste ya tiene lugar en este evento. Revisa quién va."))
        #expect(model.step == .people)
        #expect(model.selected == ["p_1", "p_2"], "Mis registros no dicen quién")
        #expect(!model.canContinueFromPeople, "Las mismas personas darían el mismo rechazo")
        #expect(!model.canConfirm)

        model.toggle("p_2")
        #expect(model.canContinueFromPeople)
        model.toggle("p_2")
        #expect(!model.canContinueFromPeople)
        model.toggle("p_2")
        await model.continueFromPeople()
        await model.confirm()
        #expect(model.step == .done)
        #expect(await repository.registerRequests.map(\.request.quote.personIds) == [["p_1", "p_2"], ["p_1"]])
    }

    @Test func aRefusalIsRememberedForItsSessionOnly() async {
        let sessions = [eventSession("se_1", at: "2026-12-20T00:00:00Z"), eventSession("se_2", at: "2026-12-21T00:00:00Z")]
        let repository = fresh(.free)
        await repository.enqueue(.alreadyRegistered(personId: "p_1", registrationId: nil))
        let model = flow(retreat(sessions: sessions), repository: repository, registrations: fresh())
        await model.loadFamily()
        model.selectSession("se_1")
        model.continueFromSession()
        await model.continueFromPeople()
        await model.confirm()

        #expect(model.problem == .init(message: "Ana López ya tiene lugar en esta función.", actions: [.changePeople]))
        #expect(model.selected.isEmpty, "Ana sale de lo elegido")
        #expect(model.hasPlace("p_1"), "Aunque mis registros no lo digan, la API sí")

        model.changePeople()
        model.back()
        model.selectSession("se_2")
        model.continueFromSession()
        #expect(!model.hasPlace("p_1"), "En la otra función no tiene lugar")
        #expect(model.canSelect("p_1"))
    }

    @Test func refusedIsUnselectedEvenIfMyRegistrationsFail() async {
        let repository = fresh()
        let places = fresh()
        await repository.enqueue(.alreadyRegistered(personId: "p_2", registrationId: nil))
        let model = flow(repository: repository, registrations: places)
        await model.loadFamily()
        model.toggle("p_2")
        await model.continueFromPeople()
        await places.setFailure(AppError(.offline))

        await model.confirm()

        #expect(model.selected == ["p_1"])
        #expect(model.hasPlace("p_2"))
    }

    @Test func placesRefreshedInAnotherSessionAreDiscarded() async throws {
        let repository = fresh()
        let places = HeldPlaces()
        await repository.enqueue(.alreadyRegistered(personId: "p_2", registrationId: nil))
        let model = flow(repository: repository, registrations: places)
        let loading = Task { await model.loadFamily() }
        await places.lists.requested()
        await places.lists.answer([])
        await loading.value
        model.toggle("p_2")
        await model.continueFromPeople()

        let confirming = Task { await model.confirm() }
        await places.lists.requested()
        session.switchAccount()
        await places.lists.answer([registration("r_1", people: ["p_3"])])
        await confirming.value

        #expect(!model.hasPlace("p_3"), "Los registros eran de la otra cuenta")
    }

    // MARK: - Resumen

    @Test func theSummaryQuotesWhatWasChosen() async throws {
        let repository = fresh()
        let model = await summary(repository: repository)

        #expect(model.step == .summary)
        #expect(await repository.quoteRequests == [QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1", "p_2"])])
        let quote = try #require(model.quote.value)
        #expect(quote.lines.map(\.name) == ["Ana López", "Luis Pérez"])
        #expect(quote.lines.map(\.detail) == ["Anticipado · 36 años", "Anticipado · 36 años"])
        #expect(quote.lines.map(\.amount) == ["$250", "$250"])
        #expect(quote.total == "$500")
        #expect(quote.places == "Quedan 8 lugares")
        #expect(quote.options.map(\.payment) == [.payLater(.cash), .card])
        #expect(quote.options.map(\.isAvailable) == [true, false], "Sin llave publicable no se cobra con tarjeta")
        #expect(quote.options.last?.detail == "El pago con tarjeta todavía no está disponible.")
        #expect(quote.options.first?.title == "Pagar en efectivo en la iglesia")
        #expect(quote.options.first?.detail == "Apartas tus lugares y pagas antes del miércoles 16 de diciembre, 12:00 a.m.")
        #expect(quote.notice == nil)
        #expect(model.payment == .payLater(.cash))
        #expect(model.confirmTitle == "Apartar lugares")
        #expect(model.canConfirm)

        model.selectPayment(.card)
        #expect(model.payment == .payLater(.cash), "No se puede elegir lo que esta versión no cobra")
    }

    @Test func noPlacesLeftIsNotSaid() {
        let quote = RegistrationQuote(
            lines: [], total: 0, deposit: 0, paymentMethods: [], payLaterAllowed: false, payBy: nil, placesLeft: 0, open: true
        )
        #expect(QuoteContent(quote, cardAvailable: false).places == nil)
    }

    @Test func freeIsConfirmed() async throws {
        let repository = fresh(.free)
        let model = await summary(.play, repository: repository, adding: [])
        #expect(model.quote.value?.options.map(\.payment) == [.free])
        #expect(model.confirmTitle == "Confirmar registro")

        await model.confirm()

        let sent = try #require(await repository.registerRequests.first)
        #expect(sent.request == RegistrationRequest(
            quote: QuoteRequest(eventId: "ev_5", sessionId: "se_1", personIds: ["p_1"]),
            expectedTotal: 0,
            payment: .free
        ))
        #expect(model.step == .done)
        #expect(model.result?.message == "Tu registro está confirmado.")
        #expect(model.result?.total == "Sin costo")
        #expect(changes.version == 1, "Inicio, «Mis eventos» y la barra vuelven a cargar")
    }

    @Test func payingLaterLeavesItSetAside() async throws {
        let repository = fresh()
        let model = await summary(repository: repository)

        await model.confirm()

        let sent = try #require(await repository.registerRequests.first)
        #expect(sent.request.expectedTotal == 50000, "El total que vio la persona")
        #expect(sent.request.payment == .payLater(.cash))
        #expect(sent.key == Keys.key(1))
        #expect(model.result?.message == "Apartamos tus lugares. Paga $500 en la iglesia antes del miércoles 16 de diciembre, 12:00 a.m.")
        #expect(model.result?.people == ["Ana López", "Luis Pérez"])
        #expect(changes.version == 1)
    }

    @Test func cardOnlyExplainsThatThisVersionCannotCharge() async {
        let repository = fresh(.cardOnly)
        let model = await summary(repository: repository)

        #expect(model.quote.value?.options.map(\.payment) == [.card])
        #expect(model.payment == nil)
        #expect(model.quote.value?.notice == "El pago con tarjeta todavía no está disponible. Puedes registrarte en la iglesia.")
        #expect(!model.canConfirm)
        await model.confirm()
        #expect(await repository.registerRequests.isEmpty)
    }

    @Test func onlyAtTheChurchSaysWhy() async {
        let atChurch = await summary(repository: fresh(.atChurch))
        #expect(atChurch.quote.value?.options.isEmpty == true)
        #expect(atChurch.payment == nil)
        #expect(atChurch.quote.value?.notice
            == "Este evento se paga en la iglesia y no se puede apartar desde la app. Regístrate en taquilla.")
        #expect(!atChurch.canConfirm)

        let depositWithoutCard = FakeRegistrationRepository.Pricing(
            adult: 25000, child: 25000, methods: [.cash, .terminal], payLaterAllowed: true, deposit: 5000
        )
        let deposit = await summary(repository: fresh(depositWithoutCard))
        #expect(deposit.quote.value?.options.isEmpty == true)
        #expect(deposit.quote.value?.notice
            == "Para apartar se pide un anticipo con tarjeta, y este evento no la acepta. Regístrate en taquilla.")
        #expect(!deposit.canConfirm)
    }

    @Test func aDepositNeedsTheCardToo() async {
        var pricing = FakeRegistrationRepository.Pricing.retreat
        pricing.deposit = 10000
        let without = await summary(repository: fresh(pricing))
        #expect(without.quote.value?.options.map(\.payment) == [.depositByCard(.cash), .card])
        #expect(!without.canConfirm)

        let withCard = await summary(repository: fresh(pricing), sheet: PreviewCardSheet())
        #expect(withCard.payment == .depositByCard(.cash))
        #expect(withCard.confirmTitle == "Pagar anticipo de $100")
        #expect(withCard.quote.value?.options.first?.detail
            == "El anticipo se paga con tarjeta en la app y el resto en efectivo en la iglesia antes del miércoles 16 de diciembre, 12:00 a.m.")
    }

    @Test func withoutTheKeyTheCardCannotBeChosen() async {
        let model = await summary(repository: fresh(.cardOnly), sheet: PreviewCardSheet(isAvailable: false))
        #expect(model.quote.value?.options.map(\.isAvailable) == [false])
        #expect(model.payment == nil)
        #expect(!model.canConfirm, "Llave publicable vacía: como sin tarjeta")
    }

    @Test func noPriceOrClosedCannotBeConfirmed() async {
        var noPrice = FakeRegistrationRepository.Pricing.retreat
        noPrice.hasPrice = false
        let withoutPrice = await summary(repository: fresh(noPrice))
        #expect(withoutPrice.quote.value?.total == nil)
        #expect(withoutPrice.quote.value?.notice == "Este evento todavía no tiene un precio para registrarse desde la app.")
        #expect(!withoutPrice.canConfirm)

        var closed = FakeRegistrationRepository.Pricing.retreat
        closed.open = false
        let notOpen = await summary(repository: fresh(closed))
        #expect(notOpen.quote.value?.notice == "El registro no está abierto ahora.")
        #expect(!notOpen.canConfirm)
    }

    // MARK: - Lo que contesta la API

    @Test func fullOrNotOpenCannotBeRetried() async {
        let cases: [(RegistrationOutcome, String)] = [
            (.eventFull(waitlistAvailable: false), "Ya no quedan lugares para este evento."),
            (
                .eventFull(waitlistAvailable: true),
                "Ya no quedan lugares. Puedes anotarte en la lista de espera: si se libera un lugar, te avisamos."
            ),
            (
                .notOpen(opensAt: Sample.date("2026-12-20T18:00:00Z"), closesAt: nil, message: ""),
                "El registro abre el domingo 20 de diciembre, 12:00 p.m."
            ),
            (
                .notOpen(opensAt: nil, closesAt: Sample.date("2026-12-10T18:00:00Z"), message: ""),
                "El registro cerró el jueves 10 de diciembre, 12:00 p.m."
            ),
            // Con las fechas de un registro que todavía no abre, pero el evento se canceló: manda lo que dice la API.
            (
                .notOpen(opensAt: Sample.date("2026-12-20T18:00:00Z"), closesAt: nil, message: "El evento se canceló."),
                "El evento se canceló."
            ),
            (.notOpen(opensAt: nil, closesAt: nil, message: "Esa función ya empezó"), "Esa función ya empezó."),
        ]
        for (outcome, text) in cases {
            let repository = fresh()
            await repository.enqueue(outcome)
            let model = await summary(repository: repository)

            await model.confirm()

            #expect(model.problem?.message == text)
            #expect(model.isBlocked)
            #expect(!model.canConfirm)
            #expect(model.step == .summary)
        }
        #expect(changes.version == 0)
    }

    @Test func fewerPlacesThanPeopleAsksToChooseFewer() async {
        var pricing = FakeRegistrationRepository.Pricing.retreat
        pricing.placesLeft = 1
        let repository = fresh(pricing)
        let model = await summary(repository: repository)
        #expect(model.quote.value?.places == "Queda 1 lugar")
        await repository.enqueue(.eventFull(waitlistAvailable: true))

        await model.confirm()

        #expect(model.problem == .init(
            message: "Solo queda 1 lugar para 2 personas. Elige a menos personas o anótate en la lista de espera.",
            actions: [.changePeople, .joinWaitlist(sessionId: nil, partySize: 2)]
        ))
        #expect(!model.isBlocked)
        model.changePeople()
        model.toggle("p_2")
        await model.continueFromPeople()
        await model.confirm()
        #expect(model.step == .done)
    }

    @Test func joiningTheListIsOfferedOnlyWhenItCanBe() async {
        var pricing = FakeRegistrationRepository.Pricing.retreat
        pricing.placesLeft = 1
        let cases: [(Bool, Set<String?>?, String, [RegistrationFlowViewModel.Problem.Action])] = [
            (false, [], "Solo queda 1 lugar para 2 personas. Elige a menos personas.", [.changePeople]),
            (true, [nil], "Solo queda 1 lugar para 2 personas. Elige a menos personas. Ya estás en la lista de espera de esta función.", [.changePeople]),
            (true, nil, "Solo queda 1 lugar para 2 personas. Elige a menos personas.", [.changePeople]),
            (true, ["se_otra"], "Solo queda 1 lugar para 2 personas. Elige a menos personas o anótate en la lista de espera.",
             [.changePeople, .joinWaitlist(sessionId: nil, partySize: 2)]),
        ]
        for (waitlist, waitlisted, text, actions) in cases {
            let repository = fresh(pricing)
            let model = await summary(repository: repository, waitlisted: waitlisted)
            await repository.enqueue(.eventFull(waitlistAvailable: waitlist))
            await model.confirm()
            #expect(model.problem == .init(message: text, actions: actions))
        }
    }

    @Test func tooManyPeopleGoesBackToChoose() async {
        let repository = fresh()
        await repository.enqueue(.partyTooLarge(maxPartySize: 1))
        let model = await summary(repository: repository)

        await model.confirm()

        #expect(model.problem == .init(message: "Puedes registrar hasta 1 persona a la vez.", actions: [.changePeople]))
        #expect(model.maxPartySize == 1)
        model.changePeople()
        #expect(model.step == .people)
        #expect(model.problem == nil)
        #expect(!model.canContinueFromPeople, "Hay que quitar a alguien")
    }

    @Test func holdExpiredCanBeTriedAgainWithANewKey() async throws {
        let repository = fresh()
        await repository.enqueue(.holdExpired)
        let model = await summary(repository: repository)

        await model.confirm()
        #expect(model.problem?.message == "Se venció el lugar que tenías apartado. Vuelve a intentarlo.")
        #expect(model.canConfirm)
        await model.confirm()

        #expect(model.step == .done)
        #expect(await repository.registerRequests.map(\.key) == [Keys.key(1), Keys.key(2)])
    }

    @Test func aMethodNotAllowedQuotesAgain() async {
        let repository = fresh()
        await repository.enqueue(.paymentMethodNotAllowed(allowed: [.card], payLaterAllowed: false))
        let model = await summary(repository: repository)
        await repository.setPricing(.cardOnly)

        await model.confirm()

        #expect(model.problem?.message == "El evento ya no acepta esa forma de pago. Revisa las opciones.")
        #expect(await repository.quoteRequests.count == 2)
        #expect(model.quote.value?.options.map(\.payment) == [.card])
        #expect(model.payment == nil)
        #expect(!model.canConfirm)
    }

    @Test func aChangedPriceIsShownAndConfirmedAgain() async throws {
        let repository = fresh()
        let model = await summary(repository: repository)
        #expect(model.quote.value?.total == "$500")
        await repository.enqueue(.priceChanged(newTotal: 60000))
        var higher = FakeRegistrationRepository.Pricing.retreat
        higher.adult = 30000
        await repository.setPricing(higher)

        await model.confirm()

        #expect(model.problem?.message == "El precio cambió: ahora el total es $600. Revisa y confirma de nuevo.")
        #expect(model.step == .summary)
        #expect(model.quote.value?.total == "$600")
        #expect(model.canConfirm)
        #expect(changes.version == 0)

        await model.confirm()

        let sent = await repository.registerRequests
        #expect(sent.map(\.request.expectedTotal) == [50000, 60000])
        #expect(sent.map(\.key) == [Keys.key(1), Keys.key(2)], "Otro total, otra llave")
        #expect(model.step == .done)
        #expect(changes.version == 1)
    }

    @Test func aFailureKeepsTheKeyForTheRetry() async {
        let repository = fresh()
        let model = await summary(repository: repository)
        await repository.setFailure(AppError(.offline))

        await model.confirm()

        #expect(model.problem?.message == "No pudimos confirmar tu registro. \(AppError(.offline).message)")
        #expect(!model.isConfirming)
        #expect(model.canConfirm)
        #expect(changes.version == 1, "Pudo llegar: lo que muestra mis registros vuelve a cargar")

        await repository.setFailure(nil)
        await model.confirm()

        #expect(await repository.registerRequests.map(\.key) == [Keys.key(1), Keys.key(1)], "Avisar no gasta la llave")
        #expect(model.step == .done)
        #expect(changes.version == 2)
    }

    // MARK: - Otra sesión y respuestas viejas

    @Test func answersOfAnotherSessionAreDiscarded() async {
        let repository = HeldRegistration()
        let model = flow(repository: repository, registrations: fresh())

        let loading = Task { await model.loadFamily() }
        await repository.members.requested()
        session.switchAccount()
        await repository.members.answer(FamilyMember.samples)
        await loading.value

        #expect(model.family == .loading, "La familia era de la otra cuenta")
        #expect(model.selected.isEmpty)
        #expect(model.sessionChanged)
        #expect(!model.canConfirm)
    }

    @Test func aQuoteOfAnotherSessionIsDiscarded() async throws {
        let repository = HeldRegistration()
        let model = try await loaded(repository)

        let quoting = Task { await model.continueFromPeople() }
        await repository.quotes.requested()
        session.switchAccount()
        await repository.quotes.answer(try await quote(["p_1"]))
        await quoting.value

        #expect(model.quote.value == nil, "La cotización era de la otra cuenta")
        #expect(!model.canConfirm)
    }

    @Test func aStaleQuoteDoesNotReplaceANewChoice() async throws {
        let repository = HeldRegistration()
        let model = try await loaded(repository)

        let first = Task { await model.continueFromPeople() }
        await repository.quotes.requested()
        // Regresa y agrega a Luis mientras llegaba la cotización de antes.
        model.back()
        model.toggle("p_2")
        await repository.quotes.answer(try await quote(["p_1"]))
        await first.value
        #expect(model.quote.value == nil, "Era de otras personas")
        #expect(!model.canConfirm)

        let second = Task { await model.continueFromPeople() }
        await repository.quotes.requested()
        await repository.quotes.answer(try await quote(["p_1", "p_2"]))
        await second.value
        #expect(model.quote.value?.lines.map(\.name) == ["Ana López", "Luis Pérez"])
        #expect(model.canConfirm)
    }

    @Test func cannotConfirmWithAnotherSession() async {
        let repository = fresh()
        let model = await summary(repository: repository)
        #expect(model.canConfirm)

        session.switchAccount()
        #expect(!model.canConfirm)
        await model.confirm()
        #expect(await repository.registerRequests.isEmpty)
    }

    @Test func aRegistrationAnsweredInAnotherSessionIsNotShown() async throws {
        let repository = HeldRegistration()
        let model = try await loaded(repository)
        let quoting = Task { await model.continueFromPeople() }
        await repository.quotes.requested()
        await repository.quotes.answer(try await quote(["p_1"]))
        await quoting.value
        #expect(model.canConfirm)

        let confirming = Task { await model.confirm() }
        await repository.outcomes.requested()
        session.isSignedIn = false
        await repository.outcomes.answer(.registered(.sample(MyRegistration.samples[0])))
        await confirming.value

        #expect(model.result == nil)
        #expect(model.step == .summary)
        #expect(!model.isConfirming)
        #expect(changes.version == 0)
    }

    @Test func anErrorOfAnotherSessionIsNotShown() async throws {
        let repository = HeldRegistration()
        let model = try await loaded(repository)
        let quoting = Task { await model.continueFromPeople() }
        await repository.quotes.requested()
        await repository.quotes.answer(try await quote(["p_1"]))
        await quoting.value

        let confirming = Task { await model.confirm() }
        await repository.outcomes.requested()
        session.switchAccount()
        await repository.outcomes.fail(AppError(.offline))
        await confirming.value

        #expect(model.problem == nil, "El error era de la otra cuenta")
        #expect(!model.isConfirming)
        #expect(changes.version == 0)
    }

    // MARK: - Ayudantes

    /// Un registro con la familia ya cargada (voy yo), con respuestas que suelta la prueba.
    private func loaded(_ repository: HeldRegistration) async throws -> RegistrationFlowViewModel {
        let model = flow(repository: repository, registrations: fresh())
        let loading = Task { await model.loadFamily() }
        await repository.members.requested()
        await repository.members.answer(FamilyMember.samples)
        await loading.value
        #expect(model.selected == ["p_1"])
        return model
    }

    /// La cotización del falso para estas personas.
    private func quote(_ people: [String]) async throws -> RegistrationQuote {
        try await fresh().quote(QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: people))
    }
}
