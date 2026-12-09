import AmistadCore
import Foundation

/// El registro y mis registros sin red, para vistas previas y pruebas.
///
/// Cotiza con precios fijos por adulto y por niño. Registrarse contesta lo que la prueba haya puesto en la
/// fila (`enqueue`) o, si no hay nada, como la API: `alreadyRegistered` si alguien ya tiene lugar según mis
/// registros próximos; si no, registra (confirmado si es gratis, apartado si se paga después) y el registro
/// nuevo aparece en mis registros próximos. Cancelar contesta según `setCancellation`.
///
/// Con tarjeta, como la API: el registro queda apartado unos minutos (`holdExpiresAt`) con su pago abierto y su
/// `clientSecret`. Lo que hace Stripe después (cobrar, rechazar, vencer el apartado) lo dice la prueba con
/// `confirmPayment`, `declinePayment` y `expireHold`, que pasan cuando se lee el registro.
public actor FakeRegistrationRepository: RegistrationRepository, MyRegistrationsRepository {
    /// Cómo cotiza.
    public struct Pricing: Sendable {
        /// Por adulto y por niño, en centavos.
        public var adult: Int
        public var child: Int
        public var methods: [PaymentMethod]
        public var payLaterAllowed: Bool
        public var deposit: Int
        public var payBy: Date?
        public var placesLeft: Int?
        public var open: Bool
        /// `false`: el evento no tiene un precio vigente (`total` nulo).
        public var hasPrice: Bool
        /// Minutos que dura el apartado mientras se paga con tarjeta.
        public var holdMinutes: Int
        /// Lo que contesta la cotización en `blockedReason` y `maxPartySize`.
        public var blockedReason: String?
        public var maxPartySize: Int?

        public init(
            adult: Int,
            child: Int,
            methods: [PaymentMethod],
            payLaterAllowed: Bool,
            deposit: Int = 0,
            payBy: Date? = nil,
            placesLeft: Int? = nil,
            open: Bool = true,
            hasPrice: Bool = true,
            holdMinutes: Int = 15,
            blockedReason: String? = nil,
            maxPartySize: Int? = nil
        ) {
            self.adult = adult
            self.child = child
            self.methods = methods
            self.payLaterAllowed = payLaterAllowed
            self.deposit = deposit
            self.payBy = payBy
            self.placesLeft = placesLeft
            self.open = open
            self.hasPrice = hasPrice
            self.holdMinutes = holdMinutes
            self.blockedReason = blockedReason
            self.maxPartySize = maxPartySize
        }

        /// $250 por adulto, niños sin costo; tarjeta o efectivo, y se puede apartar.
        public static let retreat = Pricing(
            adult: 25000,
            child: 0,
            methods: [.card, .cash],
            payLaterAllowed: true,
            payBy: Sample.date("2026-12-16T06:00:00Z"),
            placesLeft: 8
        )

        public static let free = Pricing(adult: 0, child: 0, methods: [], payLaterAllowed: false)

        /// Solo con tarjeta en la app.
        public static let cardOnly = Pricing(adult: 25000, child: 25000, methods: [.card], payLaterAllowed: false)

        /// Solo se paga en la iglesia, y ya no se puede apartar.
        public static let atChurch = Pricing(adult: 25000, child: 25000, methods: [.cash, .terminal], payLaterAllowed: false)
    }

    private var members: [FamilyMember]
    private var pricing: Pricing
    private let events: [String: RegisteredEvent]
    private var outcomes: [RegistrationOutcome] = []
    private var upcoming: [MyRegistration]
    private var past: [MyRegistration]
    private var details: [MyRegistration.ID: RegistrationDetails]
    private var cancellation = CancellationQuote(allowed: true, refusal: nil, refund: 50000, refundPercent: 100)
    private var cancelRefusal: CancellationRefusal?
    private var error: AppError?
    private var created = 0
    private var payOutcomes: [PayOutcome] = []
    private var secretDelay = 0
    /// Lo que pasa con un registro después de cierto número de lecturas (`registration(id:)`).
    private var scheduled: [MyRegistration.ID: [(reads: Int, change: Change)]] = [:]

    private enum Change {
        case revealSecret, confirm, decline(String, retryable: Bool), expire, replace(RegistrationDetails)
    }

    /// Lo que se pidió, en orden.
    public private(set) var familyRequests = 0
    public private(set) var quoteRequests: [QuoteRequest] = []
    public private(set) var registerRequests: [(request: RegistrationRequest, key: UUID)] = []
    public private(set) var listRequests: [RegistrationScope] = []
    public private(set) var detailRequests: [MyRegistration.ID] = []
    public private(set) var cancellationQuoteRequests: [MyRegistration.ID] = []
    public private(set) var cancelRequests: [(id: MyRegistration.ID, key: UUID)] = []
    public private(set) var payRequests: [(request: PayRequest, key: UUID)] = []

    /// - Parameters:
    ///   - events: los eventos a los que uno se puede registrar (para armar los registros nuevos).
    ///   - failing: si es `true`, todo falla sin conexión.
    public init(
        family: [FamilyMember] = FamilyMember.samples,
        pricing: Pricing = .retreat,
        events: [Event] = [.retreat, .play],
        upcoming: [MyRegistration] = MyRegistration.samples,
        past: [MyRegistration] = [],
        failing: Bool = false
    ) {
        members = family
        self.pricing = pricing
        self.events = Dictionary(
            events.map {
                ($0.id, RegisteredEvent(
                    id: $0.id,
                    title: $0.card.title,
                    startsOn: $0.card.startsOn,
                    endsOn: $0.card.endsOn,
                    cancelled: $0.isCancelled
                ))
            },
            uniquingKeysWith: { first, _ in first }
        )
        self.upcoming = upcoming
        self.past = past
        details = Dictionary((upcoming + past).map { ($0.id, RegistrationDetails.sample($0)) }, uniquingKeysWith: { first, _ in first })
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: AppError?) {
        self.error = error
    }

    public func setPricing(_ pricing: Pricing) {
        self.pricing = pricing
    }

    /// Las siguientes veces que se registre contesta esto, en orden.
    public func enqueue(_ outcomes: RegistrationOutcome...) {
        self.outcomes.append(contentsOf: outcomes)
    }

    /// Las siguientes veces que se pague contesta esto, en orden.
    public func enqueuePay(_ outcomes: PayOutcome...) {
        payOutcomes.append(contentsOf: outcomes)
    }

    /// Los registros con tarjeta llegan sin `clientSecret`, y aparece después de `reads` lecturas.
    public func setSecretDelay(reads: Int) {
        secretDelay = reads
    }

    /// El cobro abierto entra después de `reads` lecturas más: el registro queda confirmado (o, si era el
    /// anticipo, apartado con su anticipo pagado).
    public func confirmPayment(_ id: MyRegistration.ID, afterReads reads: Int = 0) {
        schedule(.confirm, for: id, afterReads: reads)
    }

    /// Stripe rechaza el cobro después de `reads` lecturas más. `retryable`: Stripe deja reintentarlo sobre el
    /// mismo pago (la API sigue dando su `clientSecret`).
    public func declinePayment(
        _ id: MyRegistration.ID,
        reason: String = "card_declined",
        retryable: Bool = false,
        afterReads reads: Int = 0
    ) {
        schedule(.decline(reason, retryable: retryable), for: id, afterReads: reads)
    }

    /// El apartado vence después de `reads` lecturas más: el registro queda `expired`.
    public func expireHold(_ id: MyRegistration.ID, afterReads reads: Int = 0) {
        schedule(.expire, for: id, afterReads: reads)
    }

    /// Guarda este registro tal cual: para lo que el falso no arma solo (otras reglas, otro estado, otro pago).
    public func put(_ registration: RegistrationDetails) {
        store(registration)
    }

    /// Después de `reads` lecturas más, el registro queda tal cual se da.
    public func replace(_ registration: RegistrationDetails, afterReads reads: Int) {
        schedule(.replace(registration), for: registration.id, afterReads: reads)
    }

    /// Lo que contesta `cancellationQuote`, y si `cancel` se niega.
    public func setCancellation(_ quote: CancellationQuote, refusal: CancellationRefusal? = nil) {
        cancellation = quote
        cancelRefusal = refusal
    }

    // MARK: - RegistrationRepository

    public func family() async throws -> [FamilyMember] {
        familyRequests += 1
        if let error { throw error }
        return members
    }

    public func quote(_ request: QuoteRequest) async throws -> RegistrationQuote {
        quoteRequests.append(request)
        if let error { throw error }
        let lines = request.personIds.compactMap { id in members.first { $0.personId == id } }.map { member in
            let isChild = member.role == .child
            return RegistrationQuote.Line(
                personId: member.personId,
                name: member.name,
                age: isChild ? 8 : 36,
                amount: isChild ? pricing.child : pricing.adult,
                tierLabel: isChild ? "Niños" : "Anticipado",
                countsTowardCapacity: !isChild
            )
        }
        return RegistrationQuote(
            lines: lines,
            total: pricing.hasPrice ? lines.reduce(0) { $0 + $1.amount } : nil,
            deposit: pricing.deposit,
            paymentMethods: pricing.methods,
            payLaterAllowed: pricing.payLaterAllowed,
            payBy: pricing.payBy,
            placesLeft: pricing.placesLeft,
            open: pricing.open,
            blockedReason: pricing.blockedReason,
            maxPartySize: pricing.maxPartySize
        )
    }

    public func register(_ request: RegistrationRequest, idempotencyKey: UUID) async throws -> RegistrationOutcome {
        registerRequests.append((request, idempotencyKey))
        if let error { throw error }
        if !outcomes.isEmpty {
            return outcomes.removeFirst()
        }
        let taken = upcoming.peopleWithPlace(eventId: request.quote.eventId, sessionId: request.quote.sessionId)
        if let person = request.quote.personIds.first(where: taken.contains) {
            let registration = upcoming.first { registration in
                registration.event.id == request.quote.eventId && registration.sessionId == request.quote.sessionId
                    && registration.attendees.contains { $0.isActive && $0.personId == person }
            }
            return .alreadyRegistered(personId: person, registrationId: registration?.id)
        }
        created += 1
        let pending = request.payment != .free
        let card = request.payment.needsCard
        let id = "r_new_\(created)"
        let event = events[request.quote.eventId] ?? RegisteredEvent(
            id: request.quote.eventId,
            title: LocalizedText(es: "Evento"),
            startsOn: CalendarDay(Sample.now),
            endsOn: CalendarDay(Sample.now),
            cancelled: false
        )
        let attendees = request.quote.personIds.enumerated().map { index, personId in
            RegistrationDetails.Attendee(
                id: "\(id)_a\(index + 1)",
                name: members.first { $0.personId == personId }?.name ?? "Persona",
                amount: request.expectedTotal / max(request.quote.personIds.count, 1),
                isActive: true,
                personId: personId
            )
        }
        let deposit: Bool
        if case .depositByCard = request.payment { deposit = true } else { deposit = false }
        let payment = card ? RegistrationDetails.Payment(
            id: "pay_\(id)",
            status: .pending,
            amount: deposit ? pricing.deposit : request.expectedTotal,
            isDeposit: deposit,
            clientSecret: secretDelay > 0 ? nil : "pi_\(id)_secret",
            failureReason: nil
        ) : nil
        if card, secretDelay > 0 {
            schedule(.revealSecret, for: id, afterReads: secretDelay)
        }
        let registration = RegistrationDetails(
            id: id,
            status: pending ? .pendingPayment : .confirmed,
            total: request.expectedTotal,
            amountPaid: 0,
            balanceDue: pending ? request.expectedTotal : 0,
            payBy: pending && request.payment != .card ? pricing.payBy : nil,
            holdExpiresAt: card ? Sample.now.addingTimeInterval(TimeInterval(pricing.holdMinutes * 60)) : nil,
            paymentMethod: {
                switch request.payment {
                case .free: return nil
                case .payLater(let method), .depositByCard(let method): return method
                case .card: return .card
                }
            }(),
            payment: payment,
            attendees: attendees,
            terms: .sample,
            tickets: [],
            event: event,
            sessionId: request.quote.sessionId,
            createdAt: Sample.now,
            cancelledAt: nil
        )
        details[id] = registration
        upcoming.append(registration.summary)
        return .registered(registration)
    }

    // MARK: - MyRegistrationsRepository

    public func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration] {
        listRequests.append(scope)
        if let error { throw error }
        return scope == .upcoming ? upcoming : past
    }

    public func registration(id: MyRegistration.ID) async throws -> RegistrationDetails {
        detailRequests.append(id)
        if let error { throw error }
        applyScheduled(id)
        guard let registration = details[id] else { throw AppError(.failed, code: "not_found") }
        return registration
    }

    public func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote {
        cancellationQuoteRequests.append(id)
        if let error { throw error }
        guard details[id] != nil else { throw AppError(.failed, code: "not_found") }
        return cancellation
    }

    public func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome {
        cancelRequests.append((id, idempotencyKey))
        if let error { throw error }
        guard let registration = details[id] else { throw AppError(.failed, code: "not_found") }
        if let cancelRefusal { return .notAllowed(cancelRefusal) }
        let cancelled = RegistrationDetails(
            id: registration.id,
            status: .cancelled,
            total: registration.total,
            amountPaid: registration.amountPaid - cancellation.refund,
            balanceDue: 0,
            payBy: nil,
            paymentMethod: registration.paymentMethod,
            attendees: registration.attendees.map {
                RegistrationDetails.Attendee(id: $0.id, name: $0.name, amount: $0.amount, isActive: false, personId: $0.personId)
            },
            terms: registration.terms,
            tickets: registration.tickets.map {
                TicketSummary(id: $0.id, kind: $0.kind, status: .void, code: $0.code, sessionStartsAt: $0.sessionStartsAt)
            },
            event: registration.event,
            sessionId: registration.sessionId,
            createdAt: registration.createdAt,
            cancelledAt: Sample.now
        )
        details[id] = cancelled
        upcoming = upcoming.map { $0.id == id ? cancelled.summary : $0 }
        past = past.map { $0.id == id ? cancelled.summary : $0 }
        return .cancelled(refund: cancellation.refund, registration: cancelled)
    }

    public func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome {
        payRequests.append((request, idempotencyKey))
        if let error { throw error }
        if !payOutcomes.isEmpty {
            return payOutcomes.removeFirst()
        }
        guard let registration = details[request.registrationId] else { throw AppError(.failed, code: "not_found") }
        switch registration.status {
        case .confirmed:
            return .registration(registration)
        case .pendingPayment:
            // Un solo pago abierto: se reusa si cobra el saldo (o el anticipo que falta); si no, uno nuevo.
            if let open = registration.payment, open.status == .pending || open.status == .failed,
               open.amount == registration.balanceDue || open.isDeposit {
                return .registration(registration)
            }
            let payment = RegistrationDetails.Payment(
                id: "pay_\(registration.id)_\(payRequests.count)",
                status: .pending,
                amount: registration.balanceDue,
                isDeposit: false,
                clientSecret: "pi_\(registration.id)_\(payRequests.count)_secret",
                failureReason: nil
            )
            let updated = registration.replacing(paymentMethod: .card, payment: payment)
            store(updated)
            return .registration(updated)
        default:
            return .holdExpired(message: "Venció el apartado. Empieza el registro de nuevo.")
        }
    }

    // MARK: - Lo que hace Stripe

    private func schedule(_ change: Change, for id: MyRegistration.ID, afterReads reads: Int) {
        scheduled[id, default: []].append((reads, change))
        if reads == 0 { applyScheduled(id, counting: false) }
    }

    /// Cuenta una lectura y aplica lo que ya tocaba.
    private func applyScheduled(_ id: MyRegistration.ID, counting: Bool = true) {
        guard var pending = scheduled[id] else { return }
        if counting {
            pending = pending.map { ($0.reads - 1, $0.change) }
        }
        for item in pending where item.reads <= 0 {
            apply(item.change, to: id)
        }
        scheduled[id] = pending.filter { $0.reads > 0 }
    }

    private func apply(_ change: Change, to id: MyRegistration.ID) {
        guard let registration = details[id] else { return }
        let payment = registration.payment
        switch change {
        case .revealSecret:
            store(registration.replacing(payment: payment.map {
                RegistrationDetails.Payment(id: $0.id, status: $0.status, amount: $0.amount, isDeposit: $0.isDeposit,
                                            clientSecret: "pi_\(id)_secret", failureReason: nil)
            }))
        case .confirm:
            guard let payment else { return }
            let paid = registration.amountPaid + payment.amount
            let done = RegistrationDetails.Payment(id: payment.id, status: .succeeded, amount: payment.amount,
                                                   isDeposit: payment.isDeposit, clientSecret: nil, failureReason: nil)
            store(registration.replacing(
                status: paid >= registration.total ? .confirmed : .pendingPayment,
                amountPaid: paid,
                balanceDue: max(0, registration.total - paid),
                holdExpiresAt: .some(nil),
                payment: done
            ))
        case .decline(let reason, let retryable):
            guard let payment else { return }
            store(registration.replacing(payment: RegistrationDetails.Payment(
                id: payment.id, status: .failed, amount: payment.amount, isDeposit: payment.isDeposit,
                clientSecret: retryable ? payment.clientSecret : nil, failureReason: reason
            )))
        case .replace(let replacement):
            store(replacement)
        case .expire:
            store(registration.replacing(
                status: .expired,
                balanceDue: 0,
                holdExpiresAt: .some(nil),
                payment: payment.map {
                    RegistrationDetails.Payment(id: $0.id, status: .cancelled, amount: $0.amount, isDeposit: $0.isDeposit,
                                                clientSecret: nil, failureReason: nil)
                }
            ))
        }
    }

    private func store(_ registration: RegistrationDetails) {
        details[registration.id] = registration
        upcoming = upcoming.map { $0.id == registration.id ? registration.summary : $0 }
    }
}

extension RegistrationDetails {
    /// Una copia con otros datos; lo que no se pasa se queda.
    func replacing(
        status: RegistrationStatus? = nil,
        amountPaid: Int? = nil,
        balanceDue: Int? = nil,
        holdExpiresAt: Date?? = nil,
        paymentMethod: PaymentMethod?? = nil,
        payment: Payment?? = nil,
        terms: Terms? = nil
    ) -> RegistrationDetails {
        RegistrationDetails(
            id: id,
            status: status ?? self.status,
            total: total,
            amountPaid: amountPaid ?? self.amountPaid,
            balanceDue: balanceDue ?? self.balanceDue,
            payBy: payBy,
            holdExpiresAt: holdExpiresAt ?? self.holdExpiresAt,
            paymentMethod: paymentMethod ?? self.paymentMethod,
            payment: payment ?? self.payment,
            attendees: attendees,
            terms: terms ?? self.terms,
            tickets: tickets,
            event: event,
            sessionId: sessionId,
            createdAt: createdAt,
            cancelledAt: cancelledAt,
            cancellationReason: cancellationReason,
            sessionCancelled: sessionCancelled
        )
    }
}

public extension RegistrationBarViewModel {
    /// La barra de un evento de ejemplo, con sesión o sin ella; `registered`, con mis registros de ejemplo.
    static func preview(_ event: Event = .retreat, signedIn: Bool = true, registered: Bool = false) -> RegistrationBarViewModel {
        let repository = FakeRegistrationRepository(upcoming: registered ? MyRegistration.samples : [])
        return RegistrationBarViewModel(
            event: event,
            registrations: repository,
            family: repository,
            session: FixedSession(isSignedIn: signedIn),
            changes: RegistrationChangeCounter(),
            now: { Sample.now }
        )
    }
}

public extension RegistrationFlowViewModel {
    static func preview(
        _ event: Event = .retreat,
        pricing: FakeRegistrationRepository.Pricing = .retreat,
        scenario: PreviewScenario = .samples
    ) -> RegistrationFlowViewModel {
        let repository = FakeRegistrationRepository(
            family: scenario == .empty ? [] : FamilyMember.samples,
            pricing: pricing,
            upcoming: [],
            failing: scenario == .offline
        )
        return RegistrationFlowViewModel(
            event: event,
            repository: repository,
            registrations: repository,
            session: FixedSession(isSignedIn: true),
            changes: RegistrationChangeCounter(),
            now: { Sample.now }
        )
    }
}

public extension MyEventsViewModel {
    static func preview(_ scenario: PreviewScenario = .samples) -> MyEventsViewModel {
        MyEventsViewModel(
            repository: FakeRegistrationRepository(
                upcoming: scenario == .empty ? [] : MyRegistration.samples,
                failing: scenario == .offline
            ),
            session: FixedSession(isSignedIn: true),
            changes: RegistrationChangeCounter(),
            now: { Sample.now }
        )
    }
}

public extension RegistrationDetailViewModel {
    static func preview(
        _ registration: MyRegistration = MyRegistration.samples[0],
        scenario: PreviewScenario = .samples
    ) -> RegistrationDetailViewModel {
        RegistrationDetailViewModel(
            id: registration.id,
            registration: registration,
            repository: FakeRegistrationRepository(failing: scenario == .offline),
            session: FixedSession(isSignedIn: true),
            changes: RegistrationChangeCounter(),
            now: { Sample.now }
        )
    }
}
