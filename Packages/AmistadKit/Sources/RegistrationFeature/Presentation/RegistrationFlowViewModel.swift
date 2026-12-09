import AmistadCore
import Foundation
import Observation

/// Registrarse a un evento, en una hoja: la función (si el evento tiene), quiénes van, el resumen con lo
/// que cuesta y cómo se paga, y la confirmación.
///
/// Precios, cupo y formas de pago los calcula la API (`registrationQuote`); al confirmar se manda el total
/// que vio la persona y, si cambió, la API lo dice (`priceChanged`) y se vuelve a cotizar. Cada respuesta de
/// la API tiene su texto.
///
/// Lo que se paga con tarjeta (el total o el anticipo) crea el registro apartado unos minutos y sigue al paso de
/// pago: `CardCheckout` abre la hoja y, si termina, le pregunta a la API hasta que el registro cambie. Si la
/// persona cierra la hoja, el registro sigue apartado: «Pagar ahora» (el mismo pago) o «Cancelar registro».
/// Sin cobro con tarjeta (sin llave publicable), se explica que todavía no está disponible.
///
/// Quien ya tiene lugar en el evento (o en la función) no se puede elegir: lo dicen mis registros próximos,
/// con la misma regla de la API (`peopleWithPlace`).
///
/// Con un lugar ofrecido de la lista de espera (`offer`), la función es la de la oferta (no se elige), se
/// registra a lo más a tantas personas como lugares se apartaron, y la API usa esos lugares (`waitlistEntryId`).
@MainActor
@Observable
public final class RegistrationFlowViewModel {
    public enum Step: Hashable, Sendable {
        case session, people, summary, payment, done
    }

    /// Cómo va el pago con tarjeta de un registro apartado.
    public enum CheckoutState: Hashable, Sendable {
        /// Abriendo la hoja de pago, o la hoja abierta.
        case paying
        /// La hoja terminó: preguntando a la API si ya se confirmó.
        case confirming
        /// La hoja falló: preguntando a la API si el cobro entró de todos modos, antes de decir que no se pagó.
        case checking
        /// No se pagó y el registro sigue apartado: «Pagar ahora» o «Cancelar registro». El texto dice por qué,
        /// si hay algo que decir.
        case notPaid(message: String?)
        /// La hoja terminó y la API todavía no lo confirma: se avisará solo. No se ofrece pagar otra vez.
        case processing
        /// El registro ya no está activo: venció el apartado, o se canceló fuera de este paso (la API lo contestó
        /// así al repetir la llave). El texto dice cuál; «Empezar de nuevo».
        case ended(message: String)
        /// La persona canceló el apartado aquí y los lugares quedaron libres.
        case cancelled
    }

    /// Algo que impidió registrarse, con lo que se puede hacer.
    public struct Problem: Equatable, Sendable {
        public enum Action: Hashable, Sendable {
            /// «Ver mi registro».
            case openRegistration(MyRegistration.ID)
            /// «Cambiar personas».
            case changePeople
            /// «Anotarme en la lista de espera», para tantos lugares y en esta función.
            case joinWaitlist(sessionId: String?, partySize: Int)
        }

        public let message: String
        public let actions: [Action]

        public init(message: String, actions: [Action] = []) {
            self.message = message
            self.actions = actions
        }
    }

    public private(set) var step: Step
    public let eventTitle: String

    // Función
    public let sessions: [SessionOption]
    public private(set) var sessionId: String?

    // Personas
    public private(set) var family: ViewState<[PersonOption]> = .loading
    /// Quiénes van, en el orden de la familia.
    public private(set) var selected: [String] = []
    /// Máximo de personas por registro; `nil` sin límite. La API puede corregirlo (`partyTooLarge`).
    public private(set) var maxPartySize: Int?
    /// Se agregó a alguien desde «Agregar a otra persona» y la lista no se pudo volver a cargar: se dice, con
    /// «Reintentar» (`retryAddedMember()`). Lo ya elegido se queda.
    public private(set) var addedMemberProblem: String?

    // Resumen
    public private(set) var quote: ViewState<QuoteContent> = .loading
    public private(set) var payment: RegistrationPayment?
    public private(set) var isConfirming = false
    public private(set) var problem: Problem?
    /// La API dijo que ya no se puede (lleno, cerrado): confirmar otra vez no sirve.
    public private(set) var isBlocked = false

    // Pago con tarjeta
    public private(set) var checkoutState: CheckoutState?
    /// El registro apartado que se está pagando. Cada vez que cambia (se leyó otra vez), lo que dijo un `priceChanged`
    /// anterior ya no cuenta: se manda lo leído.
    public private(set) var hold: RegistrationDetails? {
        didSet { repricedBalance = nil }
    }

    // Listo
    public private(set) var result: DoneContent?

    private let event: Event
    private let repository: any RegistrationRepository
    private let registrations: any MyRegistrationsRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let checkout: CardCheckout?
    private let register: RegisterForEvent
    private let payRegistration: PayRegistration
    private let cancelRegistration: CancelRegistration
    /// Lo que se debe ahora según la API (`priceChanged`: cambió el precio o entró un pago): lo que se espera pagar.
    private var repricedBalance: Int?
    private let now: @Sendable () -> Date
    /// La sesión con la que se abrió el registro. Lo que llegue con otra se descarta.
    private let generation: Int
    /// La cotización en pantalla, y lo que se pidió para ella.
    private var current: (request: QuoteRequest, quote: RegistrationQuote)?
    /// Mis registros próximos: quién ya tiene lugar.
    private var places: [MyRegistration] = []
    /// Quienes la API dijo que ya tienen lugar (`alreadyRegistered`), por función.
    private var refused: Set<Place> = []
    /// Ya se eligió a quien abre (la primera vez que se ve la lista).
    private var didPreselect = false
    /// Cuenta las cargas de la familia: solo la última se muestra (una vieja que llega tarde no pisa a la nueva).
    private var familyLoads = 0
    /// La última carga de la familia falló (no cuenta la cancelada).
    private var familyLoadFailed = false
    /// La persona que se acaba de agregar, mientras no aparece en la lista.
    private var addedPending: String?
    /// Lo que la API rechazó con «ya registrado» sin decir quién: esas mismas personas no se vuelven a mandar.
    private var rejected: QuoteRequest?
    /// El lugar ofrecido de la lista de espera que se acepta, si es eso. Puede volver con otra cantidad de lugares
    /// después de que venció el apartado (`offerAfterExpiry`).
    private var offer: WaitlistOffer?
    /// La lista de espera, para ver si la oferta volvió después de que venció el apartado.
    private let waitlist: (any WaitlistRepository)?
    /// Las funciones (o el evento, `nil`) en cuya lista ya estoy: ahí no se ofrece anotarse. `nil` si no se sabe:
    /// tampoco se ofrece (la barra no podría abrir la hoja).
    private let waitlisted: Set<String?>?

    private struct Place: Hashable {
        let sessionId: String?
        let personId: String
    }

    /// - Parameters:
    ///   - registrations: mis registros próximos, para saber quién de mi familia ya tiene lugar.
    ///   - checkout: el cobro con tarjeta; `nil` si la app no lo tiene.
    ///   - offer: el lugar ofrecido de la lista de espera, si se registra para aceptarlo.
    ///   - waitlisted: las funciones (o el evento, `nil`) en cuya lista ya tengo una entrada vigente; `nil` si no
    ///     se sabe.
    ///   - waitlist: la lista de espera: con un lugar ofrecido, después de que vence el apartado se vuelve a pedir
    ///     (la API devuelve la oferta si seguía vigente).
    ///   - makeKey: cómo se crea cada llave de idempotencia; las pruebas las fijan.
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        event: Event,
        repository: any RegistrationRepository,
        registrations: any MyRegistrationsRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        checkout: CardCheckout? = nil,
        offer: WaitlistOffer? = nil,
        waitlisted: Set<String?>? = [],
        waitlist: (any WaitlistRepository)? = nil,
        makeKey: @escaping () -> UUID = { UUID() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.event = event
        self.offer = offer
        self.waitlisted = waitlisted
        self.waitlist = waitlist
        self.repository = repository
        self.registrations = registrations
        self.session = session
        self.changes = changes
        self.checkout = checkout
        self.now = now
        register = RegisterForEvent(repository: repository, makeKey: makeKey)
        payRegistration = PayRegistration(repository: registrations, makeKey: makeKey)
        cancelRegistration = CancelRegistration(repository: registrations, makeKey: makeKey)
        generation = session.generation
        eventTitle = event.card.title.localized
        sessions = event.upcomingSessions(now: now()).map(SessionOption.init)
        if let offer {
            // La función y los lugares son los de la oferta.
            maxPartySize = min(event.rules.registration.maxPartySize ?? .max, offer.partySize)
            sessionId = offer.sessionId
            step = .people
        } else {
            maxPartySize = event.rules.registration.maxPartySize
            step = event.sessions.isEmpty ? .people : .session
        }
    }

    /// «Tienes 3 lugares apartados de la lista de espera hasta el …», si se acepta un lugar ofrecido.
    public var offerNote: String? {
        guard let offer else { return nil }
        let places = offer.partySize == 1 ? "1 lugar apartado" : "\(offer.partySize) lugares apartados"
        return Fmt.sentence("Tienes \(places) de la lista de espera hasta el \(Fmt.dayAndTimeInSentence(offer.expiresAt))")
    }

    /// En el resumen, con un lugar ofrecido y un pago con tarjeta (todo o el anticipo): el lugar depende de
    /// terminar el pago a tiempo (la API da por aceptado el lugar al apartar).
    public var offerPaymentNote: String? {
        guard offer != nil, payment?.needsCard == true else { return nil }
        return "Termina el pago antes de que venza el apartado: si vence, el lugar pasa a la siguiente familia."
    }

    /// «Empezar de nuevo» después de que venció el apartado. Con un lugar de la lista de espera, solo si la oferta
    /// volvió (`offerIsBack`): si no, la API ya lo dio por usado y volver a empezar con él no sirve.
    public var canStartOver: Bool {
        guard case .ended = checkoutState else { return false }
        return offer == nil || offerIsBack
    }

    /// Venció el apartado de un lugar ofrecido y la oferta volvió (seguía vigente): se puede registrar otra vez con
    /// ella.
    public private(set) var offerIsBack = false

    /// La sesión cambió (salió, o es otra cuenta) desde que se abrió: ya no se puede seguir aquí.
    public var sessionChanged: Bool {
        !session.isSignedIn || session.generation != generation
    }

    /// Hay a dónde regresar.
    public var canGoBack: Bool {
        switch step {
        case .session, .payment, .done: return false
        case .people: return !event.sessions.isEmpty && offer == nil
        case .summary: return !isConfirming
        }
    }

    public func back() {
        guard canGoBack else { return }
        problem = nil
        isBlocked = false
        switch step {
        case .people: step = .session
        case .summary: step = .people
        case .session, .payment, .done: break
        }
    }

    // MARK: - Función

    /// Sin funciones próximas a las que registrarse, por qué la lista está vacía.
    public var noSessionsText: String? {
        sessions.isEmpty ? "Este evento ya no tiene funciones próximas a las que registrarse." : nil
    }

    public func selectSession(_ id: String) {
        guard offer == nil, let option = sessions.first(where: { $0.id == id }), option.isAvailable else { return }
        sessionId = id
    }

    public var canContinueFromSession: Bool { sessionId != nil }

    public func continueFromSession() {
        guard step == .session, canContinueFromSession else { return }
        step = .people
        settleSelection()
    }

    // MARK: - Personas

    /// «Hasta 4 personas por registro».
    public var peopleNote: String? {
        guard let maxPartySize else { return nil }
        return offer == nil
            ? "Hasta \(Fmt.people(maxPartySize)) por registro"
            : "Hasta \(Fmt.people(maxPartySize)): los lugares que te apartamos"
    }

    /// Las personas para elegir, con quién ya tiene lugar.
    public var people: [PersonRow] {
        (family.value ?? []).map { person in
            let taken = hasPlace(person.id)
            return PersonRow(
                id: person.id,
                name: person.name,
                detail: taken ? "Ya tiene lugar" : person.detail,
                isSelected: isSelected(person.id),
                isSelectable: canSelect(person.id),
                hasPlace: taken
            )
        }
    }

    /// Todos en mi familia ya tienen lugar: no queda a quién registrar.
    public var everyoneHasPlace: Bool {
        guard let options = family.value, !options.isEmpty else { return false }
        return options.allSatisfy { hasPlace($0.id) }
    }

    /// Lo que se dice en lugar de la lista cuando todos ya tienen lugar.
    public var everyoneHasPlaceText: String? {
        guard everyoneHasPlace else { return nil }
        return event.sessions.isEmpty
            ? "Todos en tu familia ya tienen lugar en este evento."
            : offer == nil
                ? "Todos en tu familia ya tienen lugar en esta función. Puedes elegir otra."
                : "Todos en tu familia ya tienen lugar en esta función."
    }

    /// Trae mi familia y mis registros próximos (quién ya tiene lugar). Si hay otra carga después, esta ya no se
    /// muestra.
    public func loadFamily() async {
        familyLoads += 1
        let load = familyLoads
        family.startLoading()
        do {
            async let members = repository.family()
            async let mine = registrations.registrations(.upcoming)
            let (loadedMembers, loadedPlaces) = try await (members, mine)
            guard !sessionChanged, load == familyLoads else { return }
            familyLoadFailed = false
            let options = loadedMembers.map(PersonOption.init)
            places = loadedPlaces
            family = options.isEmpty ? .empty : .loaded(options)
            let ids = Set(options.map(\.id))
            selected = selected.filter(ids.contains)
            settleSelection()
        } catch {
            guard !sessionChanged, load == familyLoads, !isCancellation(error) else { return }
            familyLoadFailed = true
            family.fail(with: error)
        }
    }

    /// Se agregó a alguien a la familia desde «Agregar a otra persona»: la lista vuelve a cargar y la persona nueva
    /// queda elegida si cabe (no tiene lugar ya y no se pasa del máximo).
    public func memberAdded(_ personId: String) async {
        addedPending = personId
        addedMemberProblem = nil
        await loadFamily()
        guard !sessionChanged else { return }
        if family.value?.contains(where: { $0.id == personId }) == true {
            addedPending = nil
        } else if familyLoadFailed, addedPending == personId {
            addedMemberProblem = "La persona que agregaste ya está en tu familia, pero no pudimos actualizar esta lista."
            return
        }
        guard step == .people, family.value?.contains(where: { $0.id == personId }) == true,
              !isSelected(personId) else { return }
        toggle(personId)
    }

    /// «Reintentar» después de que la lista no se pudo actualizar al agregar a alguien.
    public func retryAddedMember() async {
        guard let personId = addedPending else { return }
        await memberAdded(personId)
    }

    public func isSelected(_ personId: String) -> Bool {
        selected.contains(personId)
    }

    /// Quien ya tiene lugar en el evento (o en la función elegida): no se puede elegir.
    public func hasPlace(_ personId: String) -> Bool {
        taken.contains(personId)
    }

    /// Se puede elegir: no tiene lugar ya, y ya está elegida o todavía cabe.
    public func canSelect(_ personId: String) -> Bool {
        !hasPlace(personId) && (isSelected(personId) || maxPartySize.map { selected.count < $0 } ?? true)
    }

    public func toggle(_ personId: String) {
        guard let options = family.value, options.contains(where: { $0.id == personId }) else { return }
        if isSelected(personId) {
            selected.removeAll { $0 == personId }
        } else if canSelect(personId) {
            let chosen = Set(selected + [personId])
            selected = options.map(\.id).filter(chosen.contains)
        }
    }

    public var canContinueFromPeople: Bool {
        !selected.isEmpty && selected.count <= (maxPartySize ?? .max) && !selected.contains(where: hasPlace)
            && selection != rejected
    }

    /// «Continuar»: al resumen, con la cotización.
    public func continueFromPeople() async {
        guard step == .people, canContinueFromPeople else { return }
        problem = nil
        isBlocked = false
        step = .summary
        await loadQuote()
    }

    // MARK: - Resumen

    /// Cotiza lo elegido. Lo que ya estaba elegido para pagar se queda si sigue siendo una opción.
    public func loadQuote() async {
        let request = selection
        if current?.request != request {
            current = nil
            quote = .loading
        }
        quote.startLoading()
        do {
            let answer = try await repository.quote(request)
            guard !sessionChanged else { return }
            // Ya se eligió otra cosa mientras llegaba.
            guard request == selection else { return }
            current = (request, answer)
            // El máximo de ahora lo dice la cotización (el del evento pudo cambiar desde que se abrió).
            if let max = answer.maxPartySize {
                maxPartySize = offer.map { Swift.min(max, $0.partySize) } ?? max
            }
            let options = answer.paymentOptions
            if payment.map({ !options.contains($0) || !isAvailable($0) }) ?? true {
                payment = options.first(where: isAvailable)
            }
            quote = .loaded(QuoteContent(answer, cardAvailable: cardAvailable))
        } catch {
            guard !sessionChanged else { return }
            quote.fail(with: error)
        }
    }

    public func selectPayment(_ payment: RegistrationPayment) {
        guard let options = current?.quote.paymentOptions, options.contains(payment), isAvailable(payment) else { return }
        self.payment = payment
    }

    /// El texto del botón: «Confirmar registro», «Apartar lugares», «Pagar $500».
    public var confirmTitle: String {
        guard let payment, let quote = current?.quote else { return "Confirmar registro" }
        switch payment {
        case .free: return "Confirmar registro"
        case .payLater: return "Apartar lugares"
        case .card: return "Pagar \(Fmt.money(quote.total ?? 0))"
        case .depositByCard: return "Pagar anticipo de \(Fmt.money(quote.deposit))"
        }
    }

    /// Se puede confirmar lo que se ve: la cotización es de lo elegido ahora, tiene precio, está abierta y hay
    /// una forma de pago que esta versión cobra.
    public var canConfirm: Bool {
        guard let current, current.request == selection, current.request != rejected, current.quote.total != nil,
              current.quote.open, current.quote.blockedReason == nil,
              current.request.personIds.count <= maxPartySize ?? .max,
              let payment, isAvailable(payment) else {
            return false
        }
        return !isConfirming && !isBlocked && !sessionChanged
    }

    /// Confirma con el total que se ve. Si falla sin respuesta, confirmar otra vez repite la llave.
    public func confirm() async {
        guard canConfirm, let current, let total = current.quote.total, let payment else { return }
        let request = RegistrationRequest(
            quote: current.request,
            expectedTotal: total,
            payment: payment,
            waitlistEntryId: offer?.entryId
        )
        isConfirming = true
        problem = nil
        do {
            let outcome = try await register(request)
            isConfirming = false
            guard !sessionChanged else { return }
            await handle(outcome)
        } catch {
            isConfirming = false
            guard !sessionChanged else { return }
            // Pudo llegar: lo que muestra mis registros vuelve a cargar. La llave se queda para el reintento.
            changes.record()
            problem = Problem(message: "No pudimos confirmar tu registro. \(AppError(error).message)")
        }
    }

    // MARK: - Pago con tarjeta

    /// «Pagar $500» o «Pagar anticipo de $100»: lo que cobra el pago abierto, o el saldo nuevo si cambió el precio
    /// (la API deshace el cambio hasta que se confirma, así que el pago abierto todavía trae el monto viejo).
    public var payTitle: String {
        guard let hold else { return "Pagar" }
        // Ya no falta nada (el precio bajó por debajo de lo pagado): se confirma sin cobrar (`expectedBalanceDue` 0).
        if repricedBalance == 0 { return RegistrationDetailViewModel.confirmTitle }
        if let repricedBalance, hold.payment?.isDeposit != true {
            return "Pagar \(Fmt.money(repricedBalance))"
        }
        if let payment = hold.payment, payment.status == .pending || payment.status == .failed {
            return payment.isDeposit ? "Pagar anticipo de \(Fmt.money(payment.amount))" : "Pagar \(Fmt.money(payment.amount))"
        }
        return "Pagar \(Fmt.money(repricedBalance ?? hold.balanceDue))"
    }

    /// «Tu lugar está apartado hasta las 6:42 p.m. · quedan 12 min», o que venció. `nil` sin apartado.
    public func holdText(at now: Date) -> String? {
        guard let hold, hold.status == .pendingPayment, let holdExpiresAt = hold.holdExpiresAt else { return nil }
        guard let left = Fmt.timeLeft(until: holdExpiresAt, now: now) else { return "Venció el apartado." }
        return "Tu lugar está apartado hasta las \(Fmt.time(holdExpiresAt)) · \(left)"
    }

    /// Se puede tocar «Pagar ahora» o «Cancelar registro»: no se pagó y el registro sigue apartado.
    public var canPayAgain: Bool {
        if case .notPaid = checkoutState, !sessionChanged { return !isWorking }
        return false
    }

    /// Algo está en curso: la hoja, la confirmación, la revisión tras una hoja que falló o la cancelación.
    public var isWorking: Bool {
        isCancelling || checkoutState == .paying || checkoutState == .confirming || checkoutState == .checking
    }

    public private(set) var isCancelling = false

    /// «Pagar ahora»: el mismo pago otra vez (`payRegistration` lo reabre). Tocar dos veces no abre dos hojas.
    public func payAgain() async {
        guard canPayAgain, let hold, checkout != nil else { return }
        checkoutState = .paying
        let request = PayRequest(registrationId: hold.id, expectedBalanceDue: repricedBalance ?? hold.balanceDue)
        do {
            let outcome = try await payRegistration(request)
            guard !sessionChanged else { return }
            switch outcome {
            case .registration(let registration):
                self.hold = registration
                await runCheckout(registration)
            case .holdExpired(let message):
                // Ya no se paga: venció, o la iglesia canceló su función o su evento. El `message` de la API dice cuál.
                changes.record()
                if offer == nil {
                    checkoutState = .ended(message: Fmt.sentence(message))
                } else {
                    await endOffer(refusal: message)
                }
            case .paymentFailed(_, let message):
                checkoutState = .notPaid(message: Fmt.sentence(message))
            case .paymentMethodNotAllowed:
                checkoutState = .notPaid(message: "Este registro ya no se puede pagar con tarjeta. Paga en la iglesia.")
            case .priceChanged(let newTotal, let newBalanceDue):
                // Lo que se debe ya no es lo que se vio: cambió el precio, o entró un pago entretanto. Se muestra y se
                // manda lo que la API dice que se debe; sin eso (una API anterior), se vuelve a leer el registro y es el
                // total nuevo menos lo pagado de ahora.
                let due: Int
                if let newBalanceDue {
                    due = newBalanceDue
                } else {
                    let fresh = try? await registrations.registration(id: hold.id)
                    guard !sessionChanged else { return }
                    due = max(0, newTotal - (fresh ?? hold).amountPaid)
                }
                repricedBalance = due
                let what = newTotal == hold.total ? "Lo que debes cambió" : "El precio cambió"
                checkoutState = .notPaid(message: due > 0
                    ? "\(what): ahora falta pagar \(Fmt.money(due)). Revisa y paga de nuevo."
                    : "\(what): ya no falta nada por pagar. Toca «\(RegistrationDetailViewModel.confirmTitle)» para terminar; no se cobra nada.")
            }
        } catch {
            guard !sessionChanged else { return }
            checkoutState = .notPaid(message: "No pudimos abrir el pago. \(AppError(error).message)")
        }
    }

    /// «Cancelar registro»: suelta los lugares del apartado.
    public func cancelHold() async {
        guard canPayAgain, let hold else { return }
        isCancelling = true
        defer { isCancelling = false }
        do {
            let outcome = try await cancelRegistration(hold.id)
            guard !sessionChanged else { return }
            switch outcome {
            case .cancelled(_, let registration):
                self.hold = registration
                changes.record()
                checkoutState = .cancelled
            case .notAllowed(let refusal):
                checkoutState = .notPaid(message: RegistrationDetailViewModel.text(for: refusal))
            }
        } catch {
            guard !sessionChanged else { return }
            checkoutState = .notPaid(message: "No pudimos cancelar tu registro. \(AppError(error).message)")
        }
    }

    /// «Empezar de nuevo» después de que venció (o se canceló): suelta el apartado si la API todavía lo guarda y
    /// regresa a elegir quién va.
    public func startOver() async {
        guard canStartOver, let hold else { return }
        if hold.status == .pendingPayment {
            // La API vence los apartados cada minuto: mientras, las personas todavía ocupan su lugar.
            _ = try? await cancelRegistration(hold.id)
            guard !sessionChanged else { return }
            changes.record()
        }
        self.hold = nil
        checkoutState = nil
        offerIsBack = false
        current = nil
        quote = .loading
        payment = nil
        problem = nil
        isBlocked = false
        rejected = nil
        step = .people
        await refreshPlaces()
    }

    /// «Cambiar personas», desde un problema.
    public func changePeople() {
        problem = nil
        isBlocked = false
        step = .people
    }

    // MARK: - Privado

    /// Lo que se cotiza y se confirma: el evento, la función y quiénes van ahora.
    private var selection: QuoteRequest {
        QuoteRequest(eventId: event.id, sessionId: sessionId, personIds: selected)
    }

    /// Quienes ya tienen lugar en el evento, o en la función elegida.
    private var taken: Set<String> {
        var people = places.peopleWithPlace(eventId: event.id, sessionId: sessionId)
        for place in refused where place.sessionId == sessionId {
            people.insert(place.personId)
        }
        return people
    }

    /// Quita de lo elegido a quien ya tiene lugar y, la primera vez que se ve la lista, me elige a mí si no
    /// tengo lugar.
    private func settleSelection() {
        selected.removeAll(where: hasPlace)
        guard step == .people, !didPreselect, let options = family.value else { return }
        didPreselect = true
        if selected.isEmpty, let me = options.first(where: \.isMe), !hasPlace(me.id) {
            selected = [me.id]
        }
    }

    private func isAvailable(_ payment: RegistrationPayment) -> Bool {
        !payment.needsCard || cardAvailable
    }

    private var cardAvailable: Bool {
        checkout?.isAvailable == true
    }

    private func handle(_ outcome: RegistrationOutcome) async {
        switch outcome {
        case .registered(let registration):
            changes.record()
            await show(registration)
        case .alreadyRegistered(let personId, let registrationId):
            // Mis registros cambiaron (o no los tenía al día): lo que los muestra vuelve a cargar.
            changes.record()
            let scope = event.sessions.isEmpty ? "en este evento" : "en esta función"
            // Esta selección ya no se vuelve a mandar tal cual: daría el mismo rechazo.
            rejected = selection
            guard let personId else {
                // La API no dijo quién (choque de índice): con mis registros al día se marca quién ya tiene
                // lugar, y se regresa a elegir.
                problem = Problem(
                    message: "Alguien de los que elegiste ya tiene lugar \(scope). Revisa quién va.",
                    actions: registrationId.map { [.openRegistration($0)] } ?? []
                )
                step = .people
                await refreshPlaces()
                return
            }
            let name = family.value?.first { $0.id == personId }?.name
            refused.insert(Place(sessionId: sessionId, personId: personId))
            selected.removeAll { $0 == personId }
            var actions: [Problem.Action] = [.changePeople]
            if let registrationId { actions.append(.openRegistration(registrationId)) }
            problem = Problem(
                message: name.map { "\($0) ya tiene lugar \(scope)." } ?? "Alguien de los que elegiste ya tiene lugar \(scope).",
                actions: actions
            )
            await refreshPlaces()
        case .eventFull(let waitlistAvailable):
            // Con la cotización al día se sabe si quedan menos lugares que personas o ninguno.
            await loadQuote()
            let quote = current?.quote
            let needed = quote?.lines.filter(\.countsTowardCapacity).count ?? selected.count
            // Con lista de espera (y sin un lugar ofrecido ya), se ofrece anotarse para todo el grupo, salvo que ya
            // esté en la lista de esta función (la API acepta una entrada vigente por función): entonces se dice.
            let alreadyWaiting = waitlistAvailable && offer == nil && waitlisted?.contains(sessionId) == true
            let join: [Problem.Action] = waitlistAvailable && offer == nil && waitlisted?.contains(sessionId) == false
                ? [.joinWaitlist(sessionId: sessionId, partySize: needed)]
                : []
            let waiting = alreadyWaiting ? " Ya estás en la lista de espera de esta función." : ""
            if let left = quote?.placesLeft, left > 0, left < needed {
                problem = Problem(
                    message: "Solo \(Fmt.placesLeft(left).lowercasedFirst) para \(Fmt.people(needed)). "
                        + (join.isEmpty ? "Elige a menos personas." : "Elige a menos personas o anótate en la lista de espera.")
                        + waiting,
                    actions: [.changePeople] + join
                )
            } else {
                isBlocked = true
                problem = Problem(
                    message: (!join.isEmpty
                        ? "Ya no quedan lugares. Puedes anotarte en la lista de espera: si se libera un lugar, te avisamos."
                        : "Ya no quedan lugares para este evento.") + waiting,
                    actions: join
                )
            }
        case .notOpen(let opensAt, let closesAt, let message):
            isBlocked = true
            problem = Problem(message: notOpenText(opensAt: opensAt, closesAt: closesAt, message: message))
        case .holdExpired where offer != nil:
            changes.record()
            if let back = await offerAfterExpiry() {
                // Volvió (con sus lugares de ahora): se puede confirmar otra vez con ella.
                useOffer(back)
                problem = Problem(message: Self.offerBackText(back), actions: [.changePeople])
            } else {
                // La oferta ya no está: confirmar otra vez daría lo mismo.
                isBlocked = true
                problem = Problem(message: "Venció el lugar que te apartamos de la lista de espera. Ya pasó a la siguiente familia.")
            }
        case .holdExpired:
            problem = Problem(message: "Se venció el lugar que tenías apartado. Vuelve a intentarlo.")
        case .partyTooLarge(let max):
            maxPartySize = offer.map { Swift.min(max, $0.partySize) } ?? max
            // Con un lugar ofrecido, la API dice primero el máximo del evento y luego el de la oferta (cuenta a quien
            // ocupa lugar): uno que no pasa de los lugares ofrecidos es el de la oferta.
            let message: String
            if let offer, max <= offer.partySize {
                message = max == 1 ? "El lugar que te ofrecieron es para una persona." : "El lugar que te ofrecieron es para \(max) personas."
            } else {
                message = "Puedes registrar hasta \(Fmt.people(max)) a la vez."
            }
            problem = Problem(message: message, actions: [.changePeople])
        case .paymentMethodNotAllowed:
            payment = nil
            problem = Problem(message: "El evento ya no acepta esa forma de pago. Revisa las opciones.")
            await loadQuote()
        case .priceChanged(let newTotal):
            problem = Problem(message: "El precio cambió: ahora el total es \(Fmt.money(newTotal)). Revisa y confirma de nuevo.")
            await loadQuote()
        }
    }

    /// Lo que quedó al registrarse. Con la misma llave (un reintento después de perder la respuesta), la API
    /// contesta el registro como está ahora, no como quedó: puede llegar vencido, cancelado o ya pagado. «Listo»
    /// solo con lo que de verdad quedó: confirmado, o apartado para pagar en la iglesia.
    private func show(_ registration: RegistrationDetails) async {
        switch registration.status {
        case .pendingPayment where registration.payment != nil && checkout != nil:
            // Con tarjeta queda apartado unos minutos, con su pago abierto: se cobra en el paso de pago. Si el
            // anticipo ya se pagó, `CardCheckout` lo dice sin abrir la hoja.
            hold = registration
            step = .payment
            await runCheckout(registration)
        case .expired, .cancelled:
            hold = registration
            step = .payment
            if offer == nil || registration.status == .cancelled {
                checkoutState = .ended(message: Self.endedText(registration, afterPaying: false))
            } else {
                await endOffer()
            }
        case .confirmed, .pendingPayment, .waitlisted, .unknown:
            result = DoneContent(registration)
            step = .done
        }
    }

    /// Cobra el pago abierto del registro apartado y dice cómo quedó.
    private func runCheckout(_ registration: RegistrationDetails) async {
        guard let checkout else { return }
        checkoutState = .paying
        // `CardCheckout` mira la sesión después de cada espera: si cambió, contesta `sessionChanged`.
        let outcome = await checkout.pay(
            registration,
            onConfirming: { [weak self] in self?.checkoutState = .confirming },
            onChecking: { [weak self] in self?.checkoutState = .checking }
        )
        switch outcome {
        case .paid(let paid):
            hold = paid
            changes.record()
            checkoutState = nil
            result = DoneContent(paid)
            step = .done
        case .processing(let pending):
            hold = pending
            changes.record()
            checkoutState = .processing
        case .notPaid(let pending, let reason):
            hold = pending
            checkoutState = .notPaid(message: Self.text(for: reason))
        case .expired(let ended, let afterPaying):
            hold = ended
            changes.record()
            if offer != nil, !afterPaying, ended.status == .expired {
                await endOffer()
            } else {
                checkoutState = .ended(message: Self.endedText(ended, afterPaying: afterPaying))
            }
        case .notPayable(let registration):
            hold = nil
            changes.record()
            checkoutState = nil
            result = DoneContent(registration)
            step = .done
        case .sessionChanged:
            return
        }
    }

    /// Por qué el registro ya no está activo, y qué pasa con un cobro que entre tarde (la API lo toma si todavía
    /// hay lugar y el apartado solo venció; si no, lo devuelve completo).
    /// Venció el apartado de un lugar de la lista de espera: la API ya lo dio por usado.
    static let offerLost = "Venció el apartado antes de que se pagara, y el lugar de la lista de espera pasó a la siguiente familia."

    /// La oferta volvió después de que venció el apartado: hasta cuándo y para cuántos.
    static func offerBackText(_ offer: WaitlistOffer) -> String {
        let places = offer.partySize == 1 ? "1 lugar apartado" : "\(offer.partySize) lugares apartados"
        return Fmt.sentence(
            "Venció el apartado sin pagarse, pero tu lugar de la lista de espera sigue: tienes \(places) hasta el \(Fmt.dayAndTimeInSentence(offer.expiresAt))"
        )
    }

    /// Venció el apartado de un lugar ofrecido: si la oferta volvió, se dice y se puede empezar de nuevo con ella;
    /// si no, que pasó a la siguiente familia.
    /// Venció el apartado de un lugar ofrecido (o la API dijo que ya no se paga, con su `refusal`): si la oferta volvió,
    /// se puede registrar otra vez con ella. Si no, «venció» solo si el evento y la función siguen en pie al volver a
    /// leerlos: con la función o el evento cancelados la API contesta lo mismo (`HoldExpired`), y entonces (o si no se
    /// pudieron leer) se dice lo que dice ella.
    private func endOffer(refusal: String? = nil) async {
        if let back = await offerAfterExpiry() {
            useOffer(back)
            offerIsBack = true
            checkoutState = .ended(message: Self.offerBackText(back))
        } else if let refusal, await !stillStanding() {
            checkoutState = .ended(message: Fmt.sentence(refusal))
        } else {
            checkoutState = .ended(message: Self.offerLost)
        }
    }

    /// El evento y la función del apartado siguen en pie, vueltos a leer: el evento no se canceló y la función sigue en
    /// sus funciones (lo público omite las canceladas, y una función con registros no se borra). `false` si no se
    /// pudo leer.
    private func stillStanding() async -> Bool {
        guard let waitlist, let found = try? await waitlist.event(id: event.id) else { return false }
        guard !found.event.cancelled else { return false }
        guard let sessionId = hold?.sessionId else { return true }
        return found.sessionStarts[sessionId] != nil
    }

    /// La misma oferta, si la API la devolvió y sigue vigente. Se vuelve a pedir la lista de espera.
    private func offerAfterExpiry() async -> WaitlistOffer? {
        guard let offer, let waitlist else { return nil }
        let entries = try? await waitlist.entries(eventId: event.id)
        guard !sessionChanged, let entry = entries?.first(where: { $0.id == offer.entryId }), entry.offerIsOpen(at: now()) else {
            return nil
        }
        return WaitlistOffer(entry)
    }

    private func useOffer(_ back: WaitlistOffer) {
        offer = back
        maxPartySize = Swift.min(maxPartySize ?? .max, back.partySize)
    }

    static func endedText(_ registration: RegistrationDetails, afterPaying: Bool) -> String {
        switch (registration.status, afterPaying) {
        case (.cancelled, true):
            return "Tu registro se canceló mientras se confirmaba tu pago. Si el cobro entra, se te devuelve completo."
        case (.cancelled, false):
            return "Este registro se canceló y los lugares quedaron libres. Puedes empezar de nuevo."
        case (_, true):
            return "Venció el apartado mientras se confirmaba tu pago. Si el cobro entra y todavía hay lugar, tu registro "
                + "se confirma; si no, se te devuelve completo."
        case (_, false):
            return "Venció el apartado antes de que se pagara. Los lugares quedaron libres; puedes empezar de nuevo."
        }
    }

    static func text(for reason: CardCheckout.NotPaid) -> String? {
        switch reason {
        case .canceled:
            return nil
        case .failed(let message):
            return message.isEmpty ? "No se pudo cobrar con tu tarjeta." : Fmt.sentence(message)
        case .unavailable:
            return "No pudimos abrir el pago. Inténtalo de nuevo en un momento."
        case .declined:
            return "Tu banco rechazó el cobro. Intenta con otra tarjeta."
        }
    }

    /// Vuelve a traer mis registros, para marcar a quien ya tiene lugar. Si falla, se queda lo que había.
    private func refreshPlaces() async {
        guard let mine = try? await registrations.registrations(.upcoming), !sessionChanged else { return }
        places = mine
        selected.removeAll(where: hasPlace)
    }

    /// Por qué no está abierto. El texto de la API explica cada caso (se canceló el evento o la función, ya
    /// empezó, sin precio vigente, fuera de fechas); las fechas solo se usan si no lo manda.
    private func notOpenText(opensAt: Date?, closesAt: Date?, message: String) -> String {
        if !message.isEmpty { return Fmt.sentence(message) }
        if let opensAt, opensAt > now() {
            return Fmt.sentence("El registro abre el \(Fmt.dayAndTimeInSentence(opensAt))")
        }
        if let closesAt, closesAt <= now() {
            return Fmt.sentence("El registro cerró el \(Fmt.dayAndTimeInSentence(closesAt))")
        }
        return "El registro no está abierto."
    }
}

/// Una persona para elegir, con lo que se puede hacer.
public struct PersonRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// «Tú», «Cónyuge», o «Ya tiene lugar».
    public let detail: String?
    public let isSelected: Bool
    /// Se puede tocar: no tiene lugar ya y cabe (o ya está elegida).
    public let isSelectable: Bool
    /// Ya tiene lugar en el evento o en la función: se ve apagada.
    public let hasPlace: Bool
}

/// Una función para elegir.
public struct SessionOption: Identifiable, Equatable, Sendable {
    public let id: String
    /// «Sábado 19 de diciembre, 6:00 p.m.»
    public let title: String
    /// El nombre de la función y la sala.
    public let subtitle: String?
    /// «Quedan 3 lugares», «Lleno».
    public let tag: String?
    /// Quedan lugares.
    public let isAvailable: Bool

    init(_ session: EventSession) {
        id = session.id
        title = Fmt.dayAndTime(session.startsAt)
        let parts = [session.title?.localized, session.room?.localized].compactMap { $0 }.filter { !$0.isEmpty }
        subtitle = parts.isEmpty ? nil : parts.joined(separator: " · ")
        switch session.availability {
        case .open:
            tag = nil
            isAvailable = true
        case .few(let count):
            tag = Fmt.placesLeft(count)
            isAvailable = true
        case .full:
            tag = "Lleno"
            isAvailable = false
        case .cancelled:
            tag = "Cancelada"
            isAvailable = false
        }
    }
}

/// Una persona de mi familia, para elegir quién va.
public struct PersonOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// «Tú», «Cónyuge», «Hijo o hija».
    public let detail: String?
    public let isMe: Bool

    init(_ member: FamilyMember) {
        id = member.personId
        name = member.name
        isMe = member.isMe
        detail = member.isMe ? "Tú" : member.relationship.title
    }
}

/// El resumen de la cotización.
public struct QuoteContent: Equatable, Sendable {
    public struct Line: Identifiable, Equatable, Sendable {
        public let id: Int
        public let name: String
        /// «Anticipado · 8 años».
        public let detail: String?
        /// «$250» o «Sin costo».
        public let amount: String
    }

    /// Una forma de pagar, con su texto.
    public struct PaymentOption: Identifiable, Equatable, Sendable {
        public let payment: RegistrationPayment
        public let title: String
        public let detail: String?
        /// La app la puede cobrar ahora (la tarjeta necesita la llave publicable).
        public let isAvailable: Bool

        public var id: RegistrationPayment { payment }
    }

    public let lines: [Line]
    /// «$500», «Sin costo»; `nil` sin precio vigente.
    public let total: String?
    /// «Quedan 8 lugares»; `nil` sin límite o si ya no queda ninguno.
    public let places: String?
    public let options: [PaymentOption]
    /// Por qué no se puede confirmar, si no se puede: sin precio, lo que dice la API (`blockedReason`), más personas
    /// de las que se pueden registrar, cerrado, solo en la iglesia o solo con tarjeta.
    public let notice: String?

    init(_ quote: RegistrationQuote, cardAvailable: Bool) {
        lines = quote.lines.enumerated().map { index, line in
            let parts = [line.tierLabel, line.age.map { $0 == 1 ? "1 año" : "\($0) años" }].compactMap { $0 }
            return Line(
                id: index,
                name: line.name,
                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                amount: line.amount == 0 ? "Sin costo" : Fmt.money(line.amount)
            )
        }
        total = quote.total.map { $0 == 0 ? "Sin costo" : Fmt.money($0) }
        places = quote.placesLeft.flatMap { $0 > 0 ? Fmt.placesLeft($0) : nil }
        let payBy = quote.payBy.map { " antes del \(Fmt.dayAndTimeInSentence($0))" } ?? ""
        options = quote.paymentOptions.map { payment in
            switch payment {
            case .free:
                return PaymentOption(payment: payment, title: "Sin costo", detail: "Tu registro queda confirmado.", isAvailable: true)
            case .payLater(let method):
                return PaymentOption(
                    payment: payment,
                    title: method == .terminal ? "Pagar con tarjeta en la iglesia" : "Pagar en efectivo en la iglesia",
                    detail: Fmt.sentence("Apartas tus lugares y pagas\(payBy)"),
                    isAvailable: true
                )
            case .card:
                return PaymentOption(
                    payment: payment,
                    title: "Pagar con tarjeta en la app",
                    detail: cardAvailable ? nil : "El pago con tarjeta todavía no está disponible.",
                    isAvailable: cardAvailable
                )
            case .depositByCard(let method):
                let rest = method == .terminal ? "con tarjeta en la iglesia" : "en efectivo en la iglesia"
                return PaymentOption(
                    payment: payment,
                    title: "Apartar con un anticipo de \(Fmt.money(quote.deposit))",
                    detail: cardAvailable
                        ? Fmt.sentence("El anticipo se paga con tarjeta en la app y el resto \(rest)\(payBy)")
                        : "El pago con tarjeta todavía no está disponible.",
                    isAvailable: cardAvailable
                )
            }
        }
        if quote.total == nil {
            notice = "Este evento todavía no tiene un precio para registrarse desde la app."
        } else if let blocked = quote.blockedReason {
            // Lo dice la API (p. ej., solo hay quien no ocupa lugar): no se puede confirmar así.
            notice = Fmt.sentence(blocked)
        } else if let max = quote.maxPartySize, quote.lines.count > max {
            notice = "Puedes registrar hasta \(Fmt.people(max)) a la vez. Quita a alguien para continuar."
        } else if !quote.open {
            notice = "El registro no está abierto ahora."
        } else if options.isEmpty {
            // Solo se paga en la iglesia y no se puede apartar (o apartar pide un anticipo con tarjeta que el
            // evento no acepta).
            notice = quote.payLaterAllowed
                ? "Para apartar se pide un anticipo con tarjeta, y este evento no la acepta. Regístrate en taquilla."
                : "Este evento se paga en la iglesia y no se puede apartar desde la app. Regístrate en taquilla."
        } else if !options.contains(where: \.isAvailable) {
            notice = "El pago con tarjeta todavía no está disponible. Puedes registrarte en la iglesia."
        } else {
            notice = nil
        }
    }
}

/// Lo que se muestra al terminar, según cómo quedó el registro. Cada estado tiene su texto; «¡Listo!» solo si
/// quedó lo que se pidió.
public struct DoneContent: Equatable, Sendable {
    public let registrationId: MyRegistration.ID
    /// «¡Listo!», o lo que pasó si no quedó lo que se pidió.
    public let title: String
    /// «Tu registro está confirmado.» o lo que falta pagar y hasta cuándo.
    public let message: String
    /// Quedó lo que se pidió (confirmado, o apartado para pagar en la iglesia): la pantalla lo marca como hecho.
    public let isDone: Bool
    public let people: [String]
    /// «$500», «Sin costo».
    public let total: String

    init(_ registration: RegistrationDetails) {
        registrationId = registration.id
        switch registration.status {
        case .confirmed:
            (title, message, isDone) = ("¡Listo!", "Tu registro está confirmado.", true)
        case .pendingPayment where registration.holdExpiresAt != nil:
            // Apartado unos minutos para pagar con tarjeta, sin pagar todavía.
            (title, message, isDone) = (
                "Falta pagar",
                "Tus lugares están apartados unos minutos. Termina tu pago desde «Mis eventos».",
                false
            )
        case .pendingPayment:
            let payBy = registration.payBy.map { " antes del \(Fmt.dayAndTimeInSentence($0))" } ?? ""
            (title, message, isDone) = (
                "¡Listo!",
                Fmt.sentence("Apartamos tus lugares. Paga \(Fmt.money(registration.balanceDue)) en la iglesia\(payBy)"),
                true
            )
        case .waitlisted:
            (title, message, isDone) = ("Lista de espera", "Quedaste en la lista de espera.", false)
        case .expired:
            (title, message, isDone) = ("Venció el apartado", "Venció el apartado y los lugares quedaron libres.", false)
        case .cancelled:
            (title, message, isDone) = ("Registro cancelado", "Este registro se canceló y los lugares quedaron libres.", false)
        case .unknown:
            (title, message, isDone) = (
                "Revisa tu registro",
                "No sabemos cómo quedó tu registro. Revísalo en «Mis eventos».",
                false
            )
        }
        people = registration.attendees.filter(\.isActive).map(\.name)
        total = registration.total == 0 ? "Sin costo" : Fmt.money(registration.total)
    }
}
