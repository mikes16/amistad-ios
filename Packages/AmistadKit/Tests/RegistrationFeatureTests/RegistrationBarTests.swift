import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Un evento como el congreso de ejemplo, con otras reglas de registro.
func retreat(registration: RegistrationRules? = nil, status: EventStatus = .published, sessions: [EventSession] = []) -> Event {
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
            payment: Event.retreat.rules.payment,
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
}

@MainActor
@Suite("Registro: la barra del evento")
struct RegistrationBarTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func bar(
        _ event: Event = .retreat,
        registrations: any MyRegistrationsRepository = FakeRegistrationRepository(upcoming: []),
        enabled: Bool = true
    ) -> RegistrationBarViewModel {
        RegistrationBarViewModel(
            event: event,
            registrations: registrations,
            session: session,
            changes: changes,
            isEnabled: { enabled },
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
        #expect(later.status == .opensLater("Abre el \(Fmt.dayAndTimeInSentence(opensAt))"))
        #expect(later.places == nil)

        #expect(bar(retreat(registration: rules(open: false))).status == .closed)
        #expect(bar(retreat(registration: rules(available: 0))).status == .full)

        // Con funciones: llena si ninguna tiene lugar; cerrada si ya no queda ninguna por venir.
        let full = Event.play.sessions.map {
            EventSession(id: $0.id, title: nil, room: nil, startsAt: $0.startsAt, endsAt: nil, dayId: nil,
                         capacity: 10, available: 0, isCancelled: false)
        }
        #expect(bar(retreat(sessions: full)).status == .full)
        let past = [EventSession(id: "se_0", title: nil, room: nil, startsAt: Sample.date("2026-12-01T00:00:00Z"),
                                 endsAt: nil, dayId: nil, capacity: nil, available: nil, isCancelled: false)]
        #expect(bar(retreat(sessions: past)).status == .closed)
        #expect(bar(.play).status == .open, "Una de las dos funciones tiene lugar")
    }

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
        let pending = MyRegistration(id: "r_8", status: .pendingPayment, balanceDue: 25000, event: MyRegistration.samples[0].event, tickets: [])
        let model = bar(registrations: FakeRegistrationRepository(upcoming: [pending]))
        await model.load()
        #expect(model.status == .registered(pending, text: "Tu lugar está apartado: falta pagar $250"))
    }

    @Test func withoutSessionItDoesNotAsk() async {
        let repository = FakeRegistrationRepository()
        session.isSignedIn = false
        let model = bar(registrations: repository)
        await model.load()
        #expect(model.status == .open)
        #expect(await repository.listRequests.isEmpty)
    }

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

    @Test func registeringAsksForAnAccountFirst() {
        session.isSignedIn = false
        let model = bar()

        model.register()
        #expect(model.sheet == .signIn)

        // Entró: la app cierra «Entrar» y, con el perfil listo, sigue al registro.
        session.isSignedIn = true
        model.sheet = nil
        model.continueAfterSignIn()
        #expect(model.sheet == .register)

        // Ya no espera nada.
        model.sheet = nil
        model.continueAfterSignIn()
        #expect(model.sheet == nil)
    }

    @Test func closingSignInWithoutEnteringForgetsTheRegistration() {
        session.isSignedIn = false
        let model = bar()
        model.register()
        model.sheet = nil

        // Entra después por otro lado: no se abre el registro de sorpresa.
        session.isSignedIn = true
        model.continueAfterSignIn()
        #expect(model.sheet == nil)
    }

    @Test func withSessionItGoesStraightToTheRegistration() {
        let model = bar()
        model.register()
        #expect(model.sheet == .register)
    }
}
