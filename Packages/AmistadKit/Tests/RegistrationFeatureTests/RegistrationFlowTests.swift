import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// El cobro con tarjeta del paso 3b, de mentiras: contesta lo que se le diga.
@MainActor
private final class RecordingCardPayments: CardPayments {
    private(set) var requests: [RegistrationRequest] = []
    var outcome: RegistrationOutcome = .holdExpired

    func registerAndPay(_ request: RegistrationRequest) async throws -> RegistrationOutcome {
        requests.append(request)
        return outcome
    }
}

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

@MainActor
@Suite("Registro: registrarse")
struct RegistrationFlowTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let keys = Keys()

    private func flow(
        _ event: Event = .retreat,
        repository: any RegistrationRepository,
        cardPayments: (any CardPayments)? = nil
    ) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: event,
            repository: repository,
            session: session,
            changes: changes,
            cardPayments: cardPayments,
            makeKey: keys.make,
            now: { Sample.now }
        )
    }

    /// Hasta el resumen, con las personas que se elijan además de mí.
    private func summary(
        _ event: Event = .retreat,
        repository: FakeRegistrationRepository,
        adding others: [String] = ["p_2"],
        cardPayments: (any CardPayments)? = nil
    ) async -> RegistrationFlowViewModel {
        let model = flow(event, repository: repository, cardPayments: cardPayments)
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
        let model = flow(.play, repository: FakeRegistrationRepository(pricing: .free))
        #expect(model.step == .session)
        #expect(model.sessions.map(\.id) == ["se_1", "se_2"])
        #expect(model.sessions.map(\.isAvailable) == [true, false])
        #expect(model.sessions.map(\.tag) == [nil, "Lleno"])
        #expect(model.sessions.first?.title == Fmt.dayAndTime(Event.play.sessions[0].startsAt))
        #expect(model.sessions.first?.subtitle == "Auditorio A")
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

    @Test func withoutSessionsItStartsWithThePeople() {
        let model = flow(repository: FakeRegistrationRepository())
        #expect(model.step == .people)
        #expect(!model.canGoBack)
        #expect(model.peopleNote == "Hasta 4 personas por registro")
    }

    @Test func iGoFirstAndTheMaxIsRespected() async {
        let model = flow(retreat(registration: rules(maxPartySize: 2)), repository: FakeRegistrationRepository())
        await model.loadFamily()

        #expect(model.family.value?.map(\.detail) == ["Tú", "Cónyuge", "Hijo o hija"])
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
        let model = flow(repository: FakeRegistrationRepository(family: []))
        await model.loadFamily()
        #expect(model.family == .empty)
        #expect(!model.canContinueFromPeople)
    }

    // MARK: - Resumen

    @Test func theSummaryQuotesWhatWasChosen() async throws {
        let repository = FakeRegistrationRepository()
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
        #expect(quote.options.map(\.isAvailable) == [true, false], "La tarjeta espera al paso 3b")
        #expect(quote.options.first?.title == "Pagar en efectivo en la iglesia")
        #expect(quote.notice == nil)
        #expect(model.payment == .payLater(.cash))
        #expect(model.confirmTitle == "Apartar lugares")
        #expect(model.canConfirm)

        model.selectPayment(.card)
        #expect(model.payment == .payLater(.cash), "No se puede elegir lo que esta versión no cobra")
    }

    @Test func freeIsConfirmed() async throws {
        let repository = FakeRegistrationRepository(pricing: .free)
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
        let repository = FakeRegistrationRepository()
        let model = await summary(repository: repository)

        await model.confirm()

        let sent = try #require(await repository.registerRequests.first)
        #expect(sent.request.expectedTotal == 50000, "El total que vio la persona")
        #expect(sent.request.payment == .payLater(.cash))
        #expect(sent.key == Keys.key(1))
        let payBy = Fmt.dayAndTimeInSentence(Sample.date("2026-12-16T06:00:00Z"))
        #expect(model.result?.message == "Apartamos tus lugares. Paga $500 en la iglesia antes del \(payBy).")
        #expect(model.result?.people == ["Ana López", "Luis Pérez"])
        #expect(changes.version == 1)
    }

    @Test func cardOnlyExplainsThatThisVersionCannotCharge() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly)
        let model = await summary(repository: repository)

        #expect(model.quote.value?.options.map(\.payment) == [.card])
        #expect(model.payment == nil)
        #expect(model.quote.value?.notice?.hasPrefix("Este evento se paga con tarjeta") == true)
        #expect(!model.canConfirm)
        await model.confirm()
        #expect(await repository.registerRequests.isEmpty)
    }

    @Test func aDepositNeedsTheCardToo() async {
        var pricing = FakeRegistrationRepository.Pricing.retreat
        pricing.deposit = 10000
        let without = await summary(repository: FakeRegistrationRepository(pricing: pricing))
        #expect(without.quote.value?.options.map(\.payment) == [.depositByCard(.cash), .card])
        #expect(!without.canConfirm)

        let card = RecordingCardPayments()
        let withCard = await summary(repository: FakeRegistrationRepository(pricing: pricing), cardPayments: card)
        #expect(withCard.payment == .depositByCard(.cash))
        #expect(withCard.confirmTitle == "Pagar anticipo de $100")
    }

    @Test func withCardPaymentsTheCardGoesThroughThem() async {
        let repository = FakeRegistrationRepository(pricing: .cardOnly)
        let card = RecordingCardPayments()
        let model = await summary(repository: repository, cardPayments: card)
        #expect(model.payment == .card)
        #expect(model.confirmTitle == "Pagar $500")

        await model.confirm()

        #expect(card.requests.map(\.payment) == [.card])
        #expect(await repository.registerRequests.isEmpty, "La tarjeta registra y cobra por su cuenta")
        #expect(model.problem?.message == "Se venció el lugar que tenías apartado. Vuelve a intentarlo.")
    }

    @Test func noPriceOrClosedCannotBeConfirmed() async {
        var noPrice = FakeRegistrationRepository.Pricing.retreat
        noPrice.hasPrice = false
        let withoutPrice = await summary(repository: FakeRegistrationRepository(pricing: noPrice))
        #expect(withoutPrice.quote.value?.total == nil)
        #expect(withoutPrice.quote.value?.notice == "Este evento todavía no tiene un precio para registrarse desde la app.")
        #expect(!withoutPrice.canConfirm)

        var closed = FakeRegistrationRepository.Pricing.retreat
        closed.open = false
        let notOpen = await summary(repository: FakeRegistrationRepository(pricing: closed))
        #expect(notOpen.quote.value?.notice == "El registro no está abierto ahora.")
        #expect(!notOpen.canConfirm)
    }

    // MARK: - Lo que contesta la API

    @Test func alreadyRegisteredLeadsToTheRegistration() async {
        let repository = FakeRegistrationRepository()
        await repository.enqueue(.alreadyRegistered(registrationId: "r_1"), .alreadyRegistered(registrationId: nil))
        let model = await summary(repository: repository)

        await model.confirm()
        #expect(model.problem == .init(
            message: "Alguien de los que elegiste ya está registrado a este evento.",
            action: .openRegistration("r_1")
        ))
        await model.confirm()
        #expect(model.problem?.action == nil, "Sin el id no hay a dónde llevar")
        #expect(model.step == .summary)
        #expect(changes.version == 0)
    }

    @Test func fullOrNotOpenCannotBeRetried() async {
        let opensAt = Sample.date("2026-12-20T18:00:00Z")
        let closedAt = Sample.date("2026-12-10T18:00:00Z")
        let cases: [(RegistrationOutcome, String)] = [
            (.eventFull(waitlistAvailable: false), "Ya no quedan lugares para este evento."),
            (
                .eventFull(waitlistAvailable: true),
                "Ya no quedan lugares. El evento tiene lista de espera, pero todavía no puedes anotarte desde la app."
            ),
            (
                .notOpen(opensAt: opensAt, closesAt: nil, message: "x"),
                "El registro abre el \(Fmt.dayAndTimeInSentence(opensAt))."
            ),
            (
                .notOpen(opensAt: nil, closesAt: closedAt, message: "x"),
                "El registro cerró el \(Fmt.dayAndTimeInSentence(closedAt))."
            ),
            (.notOpen(opensAt: nil, closesAt: nil, message: "El evento se canceló."), "El evento se canceló."),
        ]
        for (outcome, text) in cases {
            let repository = FakeRegistrationRepository()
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

    @Test func tooManyPeopleGoesBackToChoose() async {
        let repository = FakeRegistrationRepository()
        await repository.enqueue(.partyTooLarge(maxPartySize: 1))
        let model = await summary(repository: repository)

        await model.confirm()

        #expect(model.problem == .init(message: "Puedes registrar hasta 1 persona a la vez.", action: .changePeople))
        #expect(model.maxPartySize == 1)
        model.changePeople()
        #expect(model.step == .people)
        #expect(model.problem == nil)
        #expect(!model.canContinueFromPeople, "Hay que quitar a alguien")
    }

    @Test func holdExpiredCanBeTriedAgainWithANewKey() async throws {
        let repository = FakeRegistrationRepository()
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
        let repository = FakeRegistrationRepository()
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
        let repository = FakeRegistrationRepository()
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
        let repository = FakeRegistrationRepository()
        let model = await summary(repository: repository)
        await repository.setFailure(AppError(.offline))

        await model.confirm()

        #expect(model.problem?.message == "No pudimos confirmar tu registro. \(AppError(.offline).message)")
        #expect(!model.isConfirming)
        #expect(model.canConfirm)
        #expect(changes.version == 0)

        await repository.setFailure(nil)
        await model.confirm()

        #expect(await repository.registerRequests.map(\.key) == [Keys.key(1), Keys.key(1)])
        #expect(model.step == .done)
    }

    // MARK: - Otra sesión

    @Test func answersOfAnotherSessionAreDiscarded() async {
        let repository = HeldRegistration()
        let model = flow(repository: repository)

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

    @Test func aRegistrationAnsweredInAnotherSessionIsNotShown() async throws {
        let repository = HeldRegistration()
        let model = flow(repository: repository)

        let loading = Task { await model.loadFamily() }
        await repository.members.requested()
        await repository.members.answer(FamilyMember.samples)
        await loading.value
        let quoting = Task { await model.continueFromPeople() }
        await repository.quotes.requested()
        await repository.quotes.answer(try await FakeRegistrationRepository().quote(
            QuoteRequest(eventId: "ev_2", sessionId: nil, personIds: ["p_1"])
        ))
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
}
