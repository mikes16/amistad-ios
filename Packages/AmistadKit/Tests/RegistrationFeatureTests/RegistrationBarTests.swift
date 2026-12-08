import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Un evento como el congreso de ejemplo, con otras reglas de registro o de pago.
func retreat(
    registration: RegistrationRules? = nil,
    payment: PaymentRules? = nil,
    status: EventStatus = .published,
    sessions: [EventSession] = []
) -> Event {
    let card = Event.retreat.card
    return Event(
        card: EventCard(
            id: card.id,
            title: card.title,
            summary: card.summary,
            imageUrl: card.imageUrl,
            startsOn: card.startsOn,
            endsOn: card.endsOn,
            status: status,
            type: card.type,
            category: card.category,
            location: card.location,
            days: card.days
        ),
        description: Event.retreat.description,
        agenda: Event.retreat.agenda,
        guests: Event.retreat.guests,
        sessions: sessions,
        rules: EventRules(
            registration: registration ?? Event.retreat.rules.registration,
            payment: payment ?? Event.retreat.rules.payment,
            pricing: Event.retreat.rules.pricing,
            display: Event.retreat.rules.display
        )
    )
}

func rules(
    enabled: Bool = true,
    open: Bool = true,
    opensAt: Date? = nil,
    available: Int? = 8,
    maxPartySize: Int? = 4
) -> RegistrationRules {
    RegistrationRules(
        enabled: enabled,
        open: open,
        opensAt: opensAt,
        closesAt: nil,
        capacity: 120,
        available: available,
        maxPartySize: maxPartySize,
        waitlist: true
    )
}

/// Una función con lugar, a una hora dada.
func eventSession(_ id: String, at iso: String, available: Int? = 50) -> EventSession {
    EventSession(id: id, title: nil, room: nil, startsAt: Sample.date(iso), endsAt: nil, dayId: nil,
                 capacity: available == nil ? nil : 100, available: available, isCancelled: false)
}

/// Un registro al congreso, con quiénes ocupan lugar.
func registration(
    _ id: String,
    status: RegistrationStatus = .confirmed,
    sessionId: String? = nil,
    people: [String],
    inactive: [String] = []
) -> MyRegistration {
    MyRegistration(
        id: id,
        status: status,
        balanceDue: status == .pendingPayment ? 25000 : 0,
        event: MyRegistration.samples[0].event,
        tickets: [],
        sessionId: sessionId,
        attendees: people.map { MyRegistration.Attendee(personId: $0, isActive: true) }
            + inactive.map { MyRegistration.Attendee(personId: $0, isActive: false) }
    )
}

/// Mis registros, que contesta la prueba.
private struct HeldRegistrations: MyRegistrationsRepository {
    let held = Gate<[MyRegistration]>()

    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        try await held.wait()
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

@MainActor
@Suite("Registro: la barra del evento")
struct RegistrationBarTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func bar(
        _ event: Event = .retreat,
        registrations: any MyRegistrationsRepository = FakeRegistrationRepository(upcoming: []),
        family: [FamilyMember] = FamilyMember.samples,
        enabled: Bool = true,
        cardAvailable: Bool = false
    ) -> RegistrationBarViewModel {
        RegistrationBarViewModel(
            event: event,
            registrations: registrations,
            family: FakeRegistrationRepository(family: family),
            session: session,
            changes: changes,
            isEnabled: { enabled },
            cardAvailable: cardAvailable,
            now: { Sample.now }
        )
    }

    @Test func showsThePriceAndThePlaces() {
        let model = bar()
        #expect(model.isVisible)
        #expect(model.status == .open)
        #expect(model.price == "$250 por persona")
        #expect(model.priceNote == "Anticipado")
        #expect(model.places == "Quedan 8 lugares")

        let free = bar(.play)
        #expect(free.price == "Sin costo")
        #expect(free.priceNote == nil)
        #expect(free.places == nil, "Sin cupo no se dice cuántos quedan")
    }

    @Test func hiddenWhenThereIsNothingToOffer() {
        #expect(!bar(enabled: false).isVisible, "El registro está apagado en la configuración remota")
        #expect(!bar(retreat(registration: rules(enabled: false))).isVisible, "El evento no tiene registro")
        #expect(!bar(retreat(status: .cancelled)).isVisible, "El evento se canceló")
    }

    @Test func notOpenFullOrClosed() {
        let opensAt = Sample.date("2026-12-14T18:00:00Z")
        let later = bar(retreat(registration: rules(open: false, opensAt: opensAt)))
        #expect(later.status == .opensLater("Abre el lunes 14 de diciembre, 12:00 p.m."))
        #expect(later.places == nil)

        #expect(bar(retreat(registration: rules(open: false))).status == .closed)
        #expect(bar(retreat(registration: rules(available: 0))).status == .full)

        // Con funciones: llena si ninguna tiene lugar; cerrada si ya no queda ninguna por venir.
        let full = Event.play.sessions.map {
            EventSession(id: $0.id, title: nil, room: nil, startsAt: $0.startsAt, endsAt: nil, dayId: nil,
                         capacity: 10, available: 0, isCancelled: false)
        }
        #expect(bar(retreat(sessions: full)).status == .full)
        let past = [eventSession("se_0", at: "2026-12-01T00:00:00Z")]
        #expect(bar(retreat(sessions: past)).status == .closed)
        #expect(bar(.play).status == .open, "Una de las dos funciones tiene lugar")
    }

    // MARK: - Lo que se paga en la iglesia

    @Test func onlyAtTheChurchSaysSoBeforeStarting() {
        func payment(_ methods: [PaymentMethod], payLater: Bool, payBy: String? = "2026-12-16T06:00:00Z", deposit: DepositType = .none) -> PaymentRules {
            PaymentRules(methods: methods, payLater: PayLaterRules(enabled: payLater, payBy: payBy.map(Sample.date), deposit: deposit))
        }
        let atChurch = bar(retreat(payment: payment([.cash, .terminal], payLater: false)))
        #expect(atChurch.status == .notInApp("Este evento se paga en la iglesia. Regístrate en taquilla."))
        #expect(atChurch.places == nil)

        let expired = bar(retreat(payment: payment([.cash], payLater: true, payBy: "2026-12-10T06:00:00Z")))
        #expect(expired.status == .notInApp("Ya no se pueden apartar lugares. Regístrate y paga en taquilla."))

        let noDeadline = bar(retreat(payment: payment([.cash], payLater: true, payBy: nil)))
        #expect(noDeadline.status == .notInApp("Ya no se pueden apartar lugares. Regístrate y paga en taquilla."),
                "Sin fecha límite la API no deja apartar")

        let depositWithoutCard = bar(retreat(payment: payment([.cash], payLater: true, deposit: .fixed)))
        #expect(depositWithoutCard.status == .notInApp("Este evento se paga en la iglesia. Regístrate en taquilla."))

        let cardOnly = bar(retreat(payment: payment([.card], payLater: false)))
        #expect(cardOnly.status == .notInApp("El pago con tarjeta todavía no está disponible. Regístrate en taquilla."))
        #expect(bar(retreat(payment: payment([.card], payLater: false)), cardAvailable: true).status == .open,
                "Con la llave publicable sí se puede")

        #expect(bar(retreat(payment: payment([.cash], payLater: true))).status == .open, "Se aparta y se paga en la iglesia")
        #expect(bar(retreat(payment: payment([], payLater: false))).status == .open, "Gratis")
    }

    // MARK: - Ya registrado

    @Test func knowsWhenIAmAlreadyRegistered() async {
        let model = bar(registrations: FakeRegistrationRepository())
        await model.load()
        guard case .registered(let registration, let text) = model.status else {
            Issue.record("Ya tengo registro al retiro (r_1)")
            return
        }
        #expect(registration.id == "r_1")
        #expect(text == "Ya estás registrado")

        // Un registro cancelado no cuenta.
        let cancelled = MyRegistration(id: "r_9", status: .cancelled, balanceDue: 0, event: MyRegistration.samples[0].event, tickets: [])
        let other = bar(registrations: FakeRegistrationRepository(upcoming: [cancelled]))
        await other.load()
        #expect(other.status == .open)
    }

    @Test func aPendingRegistrationSaysWhatIsLeft() async {
        let pending = registration("r_8", status: .pendingPayment, people: ["p_1"])
        let model = bar(registrations: FakeRegistrationRepository(upcoming: [pending]))
        await model.load()
        #expect(model.status == .registered(pending, text: "Tu lugar está apartado: falta pagar $250"))
    }

    @Test func someoneElseOnlyWhenSomeoneIsLeftAndItCanBeDone() async {
        // Ana y Luis tienen lugar; Sofía no.
        let mine = registration("r_1", people: ["p_1", "p_2"])
        let model = bar(registrations: FakeRegistrationRepository(upcoming: [mine]))
        await model.load()
        #expect(model.canRegisterSomeoneElse)

        // Todos tienen lugar.
        let everyone = bar(registrations: FakeRegistrationRepository(upcoming: [mine]), family: Array(FamilyMember.samples.prefix(2)))
        await everyone.load()
        #expect(!everyone.canRegisterSomeoneElse, "No queda nadie de la familia sin lugar")

        // Quien dejó de ocupar lugar cuenta como libre.
        let released = bar(
            registrations: FakeRegistrationRepository(upcoming: [registration("r_1", people: ["p_1"], inactive: ["p_2"])]),
            family: Array(FamilyMember.samples.prefix(2))
        )
        await released.load()
        #expect(released.canRegisterSomeoneElse)

        // Lo mismo que pide «Registrarme»: abierto, con lugar y con forma de pago en la app.
        for event in [
            retreat(registration: rules(open: false)),
            retreat(registration: rules(available: 0)),
            retreat(payment: PaymentRules(methods: [.cash], payLater: PayLaterRules(enabled: false, payBy: nil, deposit: .none))),
        ] {
            let closed = bar(event, registrations: FakeRegistrationRepository(upcoming: [mine]))
            await closed.load()
            #expect(!closed.canRegisterSomeoneElse)
        }

        // Sin la familia no se ofrece.
        let failing = RegistrationBarViewModel(
            event: .retreat, registrations: FakeRegistrationRepository(upcoming: [mine]),
            family: FakeRegistrationRepository(failing: true), session: session, changes: changes, now: { Sample.now }
        )
        await failing.load()
        #expect(!failing.canRegisterSomeoneElse)
    }

    @Test func someoneElseCountsEachSession() async {
        let sessions = [eventSession("se_1", at: "2026-12-20T00:00:00Z"), eventSession("se_2", at: "2026-12-21T00:00:00Z", available: 0)]
        let everyoneInTheFirst = registration("r_1", sessionId: "se_1", people: ["p_1", "p_2", "p_3"])
        let model = bar(retreat(sessions: sessions), registrations: FakeRegistrationRepository(upcoming: [everyoneInTheFirst]))
        await model.load()
        #expect(!model.canRegisterSomeoneElse, "La otra función está llena")

        let open = [eventSession("se_1", at: "2026-12-20T00:00:00Z"), eventSession("se_2", at: "2026-12-21T00:00:00Z")]
        let other = bar(retreat(sessions: open), registrations: FakeRegistrationRepository(upcoming: [everyoneInTheFirst]))
        await other.load()
        #expect(other.canRegisterSomeoneElse, "En la otra función nadie tiene lugar")
    }

    @Test func withoutSessionItDoesNotAsk() async {
        let repository = FakeRegistrationRepository()
        session.isSignedIn = false
        let model = bar(registrations: repository)
        await model.load()
        #expect(model.status == .open)
        #expect(await repository.listRequests.isEmpty)
    }

    // MARK: - Recargar y otra sesión

    @Test func reloadsWhenIRegisterOrCancel() async {
        let repository = HeldRegistrations()
        let model = bar(registrations: repository)
        let before = model.reloadKey

        let stale = Task { await model.load() }
        await repository.held.requested()
        // Cancelo mientras llegaba la lista de antes: esa lista se descarta, ya viene la nueva.
        changes.record()
        await repository.held.answer([MyRegistration.samples[0]])
        await stale.value
        #expect(model.status == .open)
        #expect(model.reloadKey != before, "La barra vuelve a cargar")

        let fresh = Task { await model.load() }
        await repository.held.requested()
        await repository.held.answer([])
        await fresh.value
        #expect(model.status == .open)

        // Y al registrarme, lo contrario.
        changes.record()
        let afterRegistering = Task { await model.load() }
        await repository.held.requested()
        await repository.held.answer([MyRegistration.samples[0]])
        await afterRegistering.value
        guard case .registered = model.status else {
            Issue.record("Después de registrarme, ya estoy registrado")
            return
        }
    }

    @Test func aResponseOfAnotherSessionIsDiscarded() async {
        let repository = HeldRegistrations()
        let model = bar(registrations: repository)

        let loading = Task { await model.load() }
        await repository.held.requested()
        session.switchAccount()
        await repository.held.answer([MyRegistration.samples[0]])
        await loading.value

        #expect(model.status == .open, "El registro era de la cuenta anterior")
    }

    @Test func aLateAnswerOfTheOtherSessionDoesNotReplaceTheNewOne() async {
        let repository = HeldRegistrations()
        let model = bar(registrations: repository)
        let stale = Task { await model.load() }
        await repository.held.requested()

        session.switchAccount()
        let fresh = Task { await model.load() }
        await repository.held.requested(2)
        // La de la cuenta nueva llega primero; la de la anterior, después.
        let pending = registration("r_8", status: .pendingPayment, people: ["p_1"])
        await repository.held.answerNewest([pending])
        await fresh.value
        await repository.held.answer([])
        await stale.value

        #expect(model.status == .registered(pending, text: "Tu lugar está apartado: falta pagar $250"))
    }

    @Test func myRegistrationIsNotShownToTheNextAccount() async {
        let model = bar(registrations: FakeRegistrationRepository())
        await model.load()
        guard case .registered = model.status else {
            Issue.record("Ya tengo registro al retiro (r_1)")
            return
        }

        session.switchAccount()
        #expect(model.status == .open, "Sin volver a cargar, lo de la cuenta anterior ya no se ve")
        #expect(!model.canRegisterSomeoneElse)
    }

    // MARK: - Pedir cuenta y seguir

    @Test func registeringAsksForAnAccountFirst() async {
        session.isSignedIn = false
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = bar(registrations: repository)

        model.register()
        #expect(model.sheet == .signIn)

        // Entró: la app cierra «Entrar» y avisa cuando la cuenta queda lista; con mis registros ya cargados,
        // sigue al registro.
        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil, "Todavía no sabe si ya tengo lugar")
        await model.load()
        #expect(model.sheet == .register)

        // Ya no espera nada.
        model.sheet = nil
        model.accountReadinessChanged(false)
        model.accountReadinessChanged(true)
        await model.load()
        #expect(model.sheet == nil)
    }

    @Test func itContinuesWhicheverComesFirstClosingOrReady() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        session.isSignedIn = true
        await model.load()
        // La app avisa que la cuenta quedó lista antes de que termine de cerrarse «Entrar».
        model.accountReadinessChanged(true)
        #expect(model.sheet == .signIn)
        model.sheet = nil
        #expect(model.sheet == .register, "Sigue al cerrarse la hoja, sin esperar otro aviso")
    }

    @Test func itWaitsForTheAccountToBeReady() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        await model.load()
        #expect(model.sheet == nil, "Falta el perfil o hay otra hoja encima")

        model.accountReadinessChanged(true)
        #expect(model.sheet == .register)
    }

    @Test func whoAlreadyHasAPlaceIsNotSentToANewRegistration() async {
        session.isSignedIn = false
        let model = bar(registrations: FakeRegistrationRepository())
        model.register()

        // Entra con la cuenta que ya está registrada al retiro.
        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        await model.load()

        #expect(model.sheet == nil)
        guard case .registered = model.status else {
            Issue.record("La barra dice que ya tiene lugar")
            return
        }
        // Y no queda esperando para después.
        model.accountReadinessChanged(false)
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil)
    }

    @Test func closingSignInWithoutEnteringForgetsTheRegistration() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        model.sheet = nil

        // Entra después por otro lado: no se abre el registro de sorpresa.
        session.isSignedIn = true
        await model.load()
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil)
    }

    @Test func signingOutBeforeBeingReadyForgetsTheRegistration() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        // «Cerrar sesión» en «Completar perfil», antes de quedar lista.
        session.isSignedIn = false
        await model.load()
        // Más tarde entra desde «Más» y la cuenta queda lista: la barra de aquel evento no abre nada.
        session.isSignedIn = true
        await model.load()
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil)
    }

    @Test func anotherAccountBeforeBeingReadyForgetsTheRegistration() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        session.switchAccount()
        model.accountReadinessChanged(true)
        await model.load()
        #expect(model.sheet == nil)
    }

    @Test func ifMyRegistrationsFailItDoesNotOpenLater() async {
        session.isSignedIn = false
        let repository = FakeRegistrationRepository(upcoming: [], failing: true)
        let model = bar(registrations: repository)
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        await model.load()
        #expect(model.sheet == nil, "Sin mis registros no se sabe si ya tengo lugar")

        // Minutos después, cualquier cambio vuelve a cargar la barra: no se abre una hoja que nadie pidió.
        await repository.setFailure(nil)
        changes.record()
        await model.load()
        #expect(model.sheet == nil)
        #expect(model.status == .open, "Ve «Registrarme» y decide ella")
    }

    @Test func tappingRegisterItselfEndsTheWait() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        // Antes de que la cuenta quede lista, toca «Registrarme» y cierra la hoja.
        model.register()
        #expect(model.sheet == .register)
        model.sheet = nil

        await model.load()
        model.accountReadinessChanged(true)
        #expect(model.sheet == nil, "Ya no queda nada que seguir")
    }

    @Test func anOpenSheetIsNotReplaced() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        session.isSignedIn = true
        model.sheet = nil
        await model.load()
        // La app presenta otra vez «Entrar» (o cualquier hoja) antes de que la cuenta quede lista.
        model.sheet = .signIn
        model.accountReadinessChanged(true)
        #expect(model.sheet == .signIn, "No se cambia una hoja abierta por otra")
    }

    @Test func withSessionItGoesStraightToTheRegistration() {
        let model = bar()
        model.register()
        #expect(model.sheet == .register)
    }

    // MARK: - El evento vuelve a cargar

    @Test func aReloadedEventKeepsTheBar() async {
        session.isSignedIn = false
        let model = bar()
        model.register()
        #expect(model.sheet == .signIn)

        model.update(retreat(registration: rules(available: 0)))
        #expect(model.sheet == .signIn, "La hoja se queda")
        #expect(model.status == .full, "Con el cupo nuevo")

        model.update(.play)
        #expect(model.event.id == Event.retreat.id, "Otro evento no se mezcla")

        // Y sigue esperando a que entre.
        model.update(.retreat)
        session.isSignedIn = true
        model.sheet = nil
        model.accountReadinessChanged(true)
        await model.load()
        #expect(model.sheet == .register)
    }
}
