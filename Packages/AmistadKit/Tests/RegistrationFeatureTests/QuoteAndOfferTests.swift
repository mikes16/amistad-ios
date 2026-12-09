import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Lo que la cotización dice desde el 9a (`blockedReason`, `maxPartySize`), los textos propios de `PartyTooLarge` y
/// `CancellationNotAllowed`, y la oferta de la lista de espera que vuelve después de que venció el apartado.
@MainActor
@Suite("Registro: lo que dice la cotización y la oferta que vuelve")
struct QuoteAndOfferTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()
    private let offer = WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 2, expiresAt: Sample.now.addingTimeInterval(3600))

    private func flow(
        _ repository: FakeRegistrationRepository, offer: WaitlistOffer? = nil, waitlist: (any WaitlistRepository)? = nil
    ) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: .retreat, repository: repository, registrations: repository, session: session, changes: changes,
            offer: offer, waitlist: waitlist, makeKey: { UUID() }, now: { Sample.now }
        )
    }

    @Test func aBlockedQuoteSaysWhyAndCannotBeConfirmed() async {
        let repository = FakeRegistrationRepository(
            pricing: FakeRegistrationRepository.Pricing(
                adult: 25_000, child: 0, methods: [.card, .cash], payLaterAllowed: true,
                blockedReason: "Agrega al menos a una persona que ocupe lugar."
            ),
            upcoming: []
        )
        let model = flow(repository)
        await model.loadFamily()
        await model.continueFromPeople()
        #expect(model.quote.value?.notice == "Agrega al menos a una persona que ocupe lugar.")
        #expect(!model.canConfirm)
        await model.confirm()
        #expect(await repository.registerRequests.isEmpty)
    }

    @Test func theMaximumOfTheQuoteIsWhatTheSelectionRespects() async {
        // El evento decía 4 al abrir; la cotización dice 2.
        let repository = FakeRegistrationRepository(
            pricing: FakeRegistrationRepository.Pricing(adult: 25_000, child: 0, methods: [.cash], payLaterAllowed: true, maxPartySize: 2),
            upcoming: []
        )
        let model = flow(repository)
        #expect(model.maxPartySize == 4)
        await model.loadFamily()
        model.toggle("p_2")
        model.toggle("p_3")
        #expect(model.selected.count == 3)
        await model.continueFromPeople()
        #expect(model.maxPartySize == 2)
        #expect(model.quote.value?.notice == "Puedes registrar hasta 2 personas a la vez. Quita a alguien para continuar.")
        #expect(!model.canConfirm)
        model.back()
        #expect(!model.canContinueFromPeople)
        model.toggle("p_3")
        #expect(!model.canSelect("p_3"), "Ya no cabe una tercera")
        #expect(model.canContinueFromPeople)
    }

    @Test func tooManyForAnOfferedPlaceSaysSoInItsOwnWords() async {
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer)
        await model.loadFamily()
        await model.continueFromPeople()
        await repository.enqueue(.partyTooLarge(maxPartySize: 2))
        await model.confirm()
        #expect(model.problem?.message == "El lugar que te ofrecieron es para 2 personas.")

        let one = flow(repository, offer: WaitlistOffer(entryId: "w_1", sessionId: nil, partySize: 1, expiresAt: offer.expiresAt))
        await one.loadFamily()
        await one.continueFromPeople()
        await repository.enqueue(.partyTooLarge(maxPartySize: 1))
        await one.confirm()
        #expect(one.problem?.message == "El lugar que te ofrecieron es para una persona.")
    }

    @Test func aRegistrationWithSomeoneInCannotBeCancelledAndSaysWhy() {
        #expect(CancellationRefusal(apiValue: "checked_in") == .checkedIn)
        #expect(RegistrationDetailViewModel.text(for: .checkedIn) == "Ya se marcó la entrada de este registro: ya no se puede cancelar.")
        // Una razón que esta versión no conoce: el texto general, nunca truena.
        #expect(RegistrationDetailViewModel.text(for: CancellationRefusal(apiValue: "otra_cosa")) == "Este registro no se puede cancelar desde la app.")
    }

    @Test func afterHoldExpiredTheOfferThatCameBackCanBeUsed() async throws {
        // El registro de la oferta venció sin pagarse y la API devolvió la oferta (con un lugar menos).
        let waitlist = FakeTicketsRepository(entries: [entry(status: .offered, partySize: 1, offerExpiresAt: offer.expiresAt)])
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer, waitlist: waitlist)
        await model.loadFamily()
        await model.continueFromPeople()
        await repository.enqueue(.holdExpired)
        await model.confirm()
        #expect(await waitlist.entriesRequests == [Event.retreat.id], "Se vuelve a pedir la lista de espera")
        #expect(model.problem?.message == "Venció el apartado sin pagarse, pero tu lugar de la lista de espera sigue: tienes 1 lugar apartado hasta el sábado 12 de diciembre, 11:00 a.m.")
        #expect(!model.isBlocked)
        #expect(model.maxPartySize == 1)
        #expect(model.offerNote == "Tienes 1 lugar apartado de la lista de espera hasta el sábado 12 de diciembre, 11:00 a.m.")
    }

    @Test func afterHoldExpiredWithoutTheOfferItSaysItPassedOn() async {
        let waitlist = FakeTicketsRepository(entries: [entry(status: .expired, partySize: 2, offerExpiresAt: offer.expiresAt)])
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer, waitlist: waitlist)
        await model.loadFamily()
        await model.continueFromPeople()
        await repository.enqueue(.holdExpired)
        await model.confirm()
        #expect(model.problem?.message == "Venció el lugar que te apartamos de la lista de espera. Ya pasó a la siguiente familia.")
        #expect(model.isBlocked)
    }

    @Test func anOfferThatCameBackButAlreadyExpiredIsNotUsed() async {
        // La entrada sigue «ofrecida» en la lista, pero su hora ya pasó (la API todavía no la marca vencida).
        let waitlist = FakeTicketsRepository(entries: [entry(status: .offered, partySize: 2, offerExpiresAt: Sample.now.addingTimeInterval(-60))])
        let repository = FakeRegistrationRepository(upcoming: [])
        let model = flow(repository, offer: offer, waitlist: waitlist)
        await model.loadFamily()
        await model.continueFromPeople()
        await repository.enqueue(.holdExpired)
        await model.confirm()
        #expect(model.problem?.message == "Venció el lugar que te apartamos de la lista de espera. Ya pasó a la siguiente familia.")
        #expect(model.isBlocked)
    }

    @Test func whenTheCardHoldOfAnOfferExpiresAndTheOfferCameBackItStartsOverWithIt() async throws {
        let waitlist = FakeTicketsRepository(entries: [entry(status: .offered, partySize: 2, offerExpiresAt: offer.expiresAt)])
        let repository = FakeRegistrationRepository(pricing: .cardOnly, upcoming: [])
        let model = RegistrationFlowViewModel(
            event: .retreat, repository: repository, registrations: repository, session: session, changes: changes,
            checkout: CardCheckout(registrations: repository, sheet: PreviewCardSheet(results: [.canceled]), session: session,
                                   submitted: SubmittedCardPayments(), sleep: { _ in }, now: { Sample.now }),
            offer: offer, waitlist: waitlist, makeKey: { UUID() }, now: { Sample.now }
        )
        await model.loadFamily()
        await model.continueFromPeople()
        await model.confirm()
        await repository.enqueuePay(.holdExpired(message: "Venció el apartado. Empieza el registro de nuevo."))
        await model.payAgain()
        #expect(model.checkoutState == .ended(message: "Venció el apartado sin pagarse, pero tu lugar de la lista de espera sigue: tienes 2 lugares apartados hasta el sábado 12 de diciembre, 11:00 a.m."))
        #expect(model.canStartOver)
        await model.startOver()
        #expect(model.step == .people)
        await model.continueFromPeople()
        await model.confirm()
        #expect(await repository.registerRequests.last?.request.waitlistEntryId == "w_1")
    }
}
