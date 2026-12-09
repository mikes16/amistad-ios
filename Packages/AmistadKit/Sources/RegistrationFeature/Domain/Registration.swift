import AmistadCore
import Foundation

// Registrarse a un evento, ver mis registros y cancelarlos. Precios, cupo y si se puede cancelar los
// calcula la API; la app los muestra y decide qué ofrecer según lo que contesta.

/// `upcoming`: eventos que no han terminado. `past`: los que ya terminaron.
public enum RegistrationScope: String, Hashable, Sendable {
    case upcoming, past
}

/// Quiénes de mi familia ya tienen lugar en un evento, según mis registros.
///
/// Es la regla con la que la API rechaza registrar dos veces a una persona (`AlreadyRegistered`, en
/// `assertNotRegistered`): una persona tiene lugar mientras su renglón en un registro del evento está activo
/// (pagado, apartado o por confirmar; se apaga al cancelar, vencer o quitarla). En un evento sin funciones
/// cuenta el evento; con funciones, cada función por separado.
public extension Sequence where Element == MyRegistration {
    func peopleWithPlace(eventId: String, sessionId: String?) -> Set<String> {
        var people: Set<String> = []
        for registration in self where registration.event.id == eventId && registration.sessionId == sessionId {
            for attendee in registration.attendees where attendee.isActive {
                if let personId = attendee.personId { people.insert(personId) }
            }
        }
        return people
    }
}

/// Para cotizar: a qué evento (y función) y quiénes van.
public struct QuoteRequest: Hashable, Sendable {
    public let eventId: String
    /// La función; obligatoria si el evento tiene funciones.
    public let sessionId: String?
    /// Quiénes van, en el orden de la familia.
    public let personIds: [String]

    public init(eventId: String, sessionId: String?, personIds: [String]) {
        self.eventId = eventId
        self.sessionId = sessionId
        self.personIds = personIds
    }
}

/// Lo que costaría registrarse ahora. No aparta nada.
public struct RegistrationQuote: Hashable, Sendable {
    /// El precio de una persona.
    public struct Line: Hashable, Sendable {
        public let personId: String?
        public let name: String
        /// La edad el día del evento; `nil` sin fecha de nacimiento.
        public let age: Int?
        /// En centavos.
        public let amount: Int
        /// La etapa de precio que aplica: «Anticipado», «Niños».
        public let tierLabel: String?
        /// Si ocupa lugar (los niños pueden no contar).
        public let countsTowardCapacity: Bool

        public init(personId: String?, name: String, age: Int?, amount: Int, tierLabel: String?, countsTowardCapacity: Bool) {
            self.personId = personId
            self.name = name
            self.age = age
            self.amount = amount
            self.tierLabel = tierLabel
            self.countsTowardCapacity = countsTowardCapacity
        }
    }

    public let lines: [Line]
    /// En centavos; `nil` si no hay un precio vigente.
    public let total: Int?
    /// El anticipo que se cobraría al apartar, en centavos (0 sin anticipo).
    public let deposit: Int
    /// Formas de pago del evento; vacía si es gratuito.
    public let paymentMethods: [PaymentMethod]
    /// Si se puede apartar y pagar después.
    public let payLaterAllowed: Bool
    /// Hasta cuándo se paga un apartado.
    public let payBy: Date?
    /// Lugares que quedan; `nil` sin límite.
    public let placesLeft: Int?
    /// Si el registro está abierto ahora.
    public let open: Bool
    /// Por qué no se podría confirmar así, aunque sale la cotización («Agrega al menos a una persona que ocupe
    /// lugar.»); `nil` si se puede.
    public let blockedReason: String?
    /// Cuántas personas se pueden registrar a la vez (`PartyTooLarge` con más); `nil` sin límite.
    public let maxPartySize: Int?

    public init(
        lines: [Line],
        total: Int?,
        deposit: Int,
        paymentMethods: [PaymentMethod],
        payLaterAllowed: Bool,
        payBy: Date?,
        placesLeft: Int?,
        open: Bool,
        blockedReason: String? = nil,
        maxPartySize: Int? = nil
    ) {
        self.lines = lines
        self.total = total
        self.deposit = deposit
        self.paymentMethods = paymentMethods
        self.payLaterAllowed = payLaterAllowed
        self.payBy = payBy
        self.placesLeft = placesLeft
        self.open = open
        self.blockedReason = blockedReason
        self.maxPartySize = maxPartySize
    }

    /// Las formas de pagar este registro, en el orden en que se ofrecen: gratuito; apartar y pagar en
    /// taquilla (sin anticipo); con tarjeta, todo o el anticipo de un apartado. Vacía sin precio vigente.
    ///
    /// Son las mismas reglas con las que la API acepta o rechaza `createRegistration`: un apartado necesita
    /// que se permita apartar, y un anticipo se cobra siempre con tarjeta.
    public var paymentOptions: [RegistrationPayment] {
        guard let total else { return [] }
        if total == 0 || paymentMethods.isEmpty { return [.free] }
        var options: [RegistrationPayment] = []
        let card = paymentMethods.contains(.card)
        if payLaterAllowed {
            for method in paymentMethods where method == .cash || method == .terminal {
                if deposit == 0 {
                    options.append(.payLater(method))
                } else if card {
                    options.append(.depositByCard(method))
                }
            }
        }
        if card {
            options.append(.card)
        }
        return options
    }
}

/// Por qué las reglas de pago de un evento no dejan registrarse desde la app, aunque el registro esté abierto.
public enum InAppPaymentBlock: Hashable, Sendable {
    /// Solo se paga en la iglesia (efectivo o terminal) y no se puede apartar, o apartar pide un anticipo con
    /// tarjeta que el evento no acepta.
    case payAtChurch
    /// Se podía apartar y pagar en la iglesia, pero ya pasó la fecha para hacerlo.
    case payLaterClosed
    /// Hay que pagar con tarjeta en la app (todo o el anticipo) y esta versión todavía no cobra con tarjeta.
    case needsCard
}

public extension EventRules {
    /// Por qué no hay ninguna forma de pagar desde la app; `nil` si la hay. Son las reglas con que la API
    /// acepta `createRegistration`: gratis; apartar y pagar en la iglesia mientras `payLater.payBy` no pase y
    /// sin anticipo; o con tarjeta (todo, o el anticipo de un apartado). Antes de empezar se decide con las
    /// reglas del evento; en el resumen manda la cotización.
    ///
    /// - Parameter cardAvailable: si la app ya cobra con tarjeta (paso 3b).
    func inAppPaymentBlock(cardAvailable: Bool, now: Date) -> InAppPaymentBlock? {
        if payment.isFree || pricing.currentTier?.amount == 0 { return nil }
        let methods = payment.methods
        let atChurch = methods.contains(.cash) || methods.contains(.terminal)
        let card = methods.contains(.card)
        let payLater = payment.payLater
        let payLaterOpen = payLater.enabled && (payLater.payBy.map { $0 > now } ?? false)
        let deposit = payLater.deposit == .fixed || payLater.deposit == .percent
        if payLaterOpen, atChurch, !deposit { return nil }
        if card, cardAvailable { return nil }
        if card { return .needsCard }
        if payLater.enabled, atChurch, !payLaterOpen { return .payLaterClosed }
        return .payAtChurch
    }
}

/// Cómo se paga un registro.
public enum RegistrationPayment: Hashable, Sendable {
    /// Gratuito: queda confirmado, con sus boletos.
    case free
    /// Se apartan los lugares y se paga después en taquilla, en efectivo o con terminal, sin anticipo.
    case payLater(PaymentMethod)
    /// Todo con tarjeta, en la app.
    case card
    /// Se aparta con un anticipo con tarjeta y el resto se paga en taquilla.
    case depositByCard(PaymentMethod)

    /// Necesita cobrar con tarjeta en la app (paso 3b).
    public var needsCard: Bool {
        switch self {
        case .free, .payLater: return false
        case .card, .depositByCard: return true
        }
    }
}

/// Lo que se manda para registrarse.
public struct RegistrationRequest: Hashable, Sendable {
    public let quote: QuoteRequest
    /// El total que vio la persona, en centavos. Si ya no es ese, la API contesta `priceChanged`.
    public let expectedTotal: Int
    public let payment: RegistrationPayment
    /// La entrada de la lista de espera cuyo lugar ofrecido se acepta: usa los lugares apartados por la oferta.
    public let waitlistEntryId: WaitlistEntry.ID?

    public init(quote: QuoteRequest, expectedTotal: Int, payment: RegistrationPayment, waitlistEntryId: WaitlistEntry.ID? = nil) {
        self.quote = quote
        self.expectedTotal = expectedTotal
        self.payment = payment
        self.waitlistEntryId = waitlistEntryId
    }
}

/// Lo que contestó la API al registrarse: el registro, o por qué no se pudo.
public enum RegistrationOutcome: Hashable, Sendable {
    case registered(RegistrationDetails)
    /// Alguien de los que van ya tiene lugar en el evento (o en esa función): quién, si se sabe, y su
    /// registro, si es de mi familia (puede no venir).
    case alreadyRegistered(personId: String?, registrationId: String?)
    /// Ya no hay lugares.
    case eventFull(waitlistAvailable: Bool)
    /// El registro aún no abre, ya cerró, el evento se canceló o la función ya empezó. `message` es el texto
    /// de la API, para lo que las fechas no explican.
    case notOpen(opensAt: Date?, closesAt: Date?, message: String)
    /// Venció el lugar apartado antes de pagar.
    case holdExpired
    /// Más personas de las que el evento permite por registro.
    case partyTooLarge(maxPartySize: Int)
    /// El evento no acepta esa forma de pago o no permite apartar.
    case paymentMethodNotAllowed(allowed: [PaymentMethod], payLaterAllowed: Bool)
    /// Cambió la etapa de precio: el total nuevo, en centavos.
    case priceChanged(newTotal: Int)
}

/// Un registro completo: personas, pago, las reglas con que se hizo y sus boletos.
public struct RegistrationDetails: Identifiable, Hashable, Sendable {
    public struct Attendee: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        /// En centavos.
        public let amount: Int
        /// Si ocupa lugar (deja de ocuparlo al cancelar o vencer).
        public let isActive: Bool
        public let personId: String?

        public init(id: String, name: String, amount: Int, isActive: Bool, personId: String?) {
            self.id = id
            self.name = name
            self.amount = amount
            self.isActive = isActive
            self.personId = personId
        }
    }

    /// Un escalón de reembolso: hasta cuántas horas antes del evento y cuánto se devuelve.
    public struct CancellationStep: Hashable, Sendable {
        public let untilHoursBefore: Int
        public let refundPercent: Int

        public init(untilHoursBefore: Int, refundPercent: Int) {
            self.untilHoursBefore = untilHoursBefore
            self.refundPercent = refundPercent
        }
    }

    /// Un cobro del registro: el pago con tarjeta abierto o, si no hay, el último.
    public struct Payment: Identifiable, Hashable, Sendable {
        public enum Status: String, Sendable {
            case pending, succeeded, failed, cancelled, unknown

            public init(apiValue: String) {
                self = Status(rawValue: apiValue) ?? .unknown
            }
        }

        public let id: String
        public let status: Status
        /// En centavos.
        public let amount: Int
        /// Si es el anticipo de un apartado.
        public let isDeposit: Bool
        /// Para cobrar con la hoja de pago. Solo en un pago con tarjeta pendiente (o rechazado que se puede
        /// reintentar); puede llegar `null` un momento después de crearse.
        public let clientSecret: String?
        public let failureReason: String?

        public init(id: String, status: Status, amount: Int, isDeposit: Bool, clientSecret: String?, failureReason: String?) {
            self.id = id
            self.status = status
            self.amount = amount
            self.isDeposit = isDeposit
            self.clientSecret = clientSecret
            self.failureReason = failureReason
        }
    }

    /// Las reglas con las que se hizo el registro; no cambian aunque el evento cambie.
    public struct Terms: Hashable, Sendable {
        public let cancelByAttendee: Bool
        /// De mayor a menor anticipación.
        public let cancellationSteps: [CancellationStep]
        public let paymentMethods: [PaymentMethod]
        public let payLaterEnabled: Bool
        public let payBy: Date?
        public let depositRefundable: Bool
        public let keepsPrice: Bool

        public init(
            cancelByAttendee: Bool,
            cancellationSteps: [CancellationStep],
            paymentMethods: [PaymentMethod],
            payLaterEnabled: Bool,
            payBy: Date?,
            depositRefundable: Bool,
            keepsPrice: Bool
        ) {
            self.cancelByAttendee = cancelByAttendee
            self.cancellationSteps = cancellationSteps
            self.paymentMethods = paymentMethods
            self.payLaterEnabled = payLaterEnabled
            self.payBy = payBy
            self.depositRefundable = depositRefundable
            self.keepsPrice = keepsPrice
        }
    }

    public let id: String
    public let status: RegistrationStatus
    /// En centavos.
    public let total: Int
    /// Pagado hasta ahora, neto de reembolsos.
    public let amountPaid: Int
    /// Lo que falta por pagar; 0 si no está pendiente de pago.
    public let balanceDue: Int
    /// La fecha límite para pagar un apartado.
    public let payBy: Date?
    /// Hasta cuándo se guardan los lugares mientras se paga con tarjeta. `nil` si no hay apartado de tarjeta.
    public let holdExpiresAt: Date?
    /// `nil` si es gratuito.
    public let paymentMethod: PaymentMethod?
    /// El pago con tarjeta abierto o, si no hay, el último.
    public let payment: Payment?
    public let attendees: [Attendee]
    public let terms: Terms
    public let tickets: [TicketSummary]
    public let event: RegisteredEvent
    public let sessionId: String?
    public let createdAt: Date
    public let cancelledAt: Date?
    /// Por qué se canceló; `nil` si no está cancelado, o si se canceló antes de que la API lo guardara.
    public let cancellationReason: CancellationReason?
    /// La iglesia ya canceló su función, aunque el registro todavía no esté cancelado (el servicio de la API lo cancela
    /// segundos después).
    public let sessionCancelled: Bool

    public init(
        id: String,
        status: RegistrationStatus,
        total: Int,
        amountPaid: Int,
        balanceDue: Int,
        payBy: Date?,
        holdExpiresAt: Date? = nil,
        paymentMethod: PaymentMethod?,
        payment: Payment? = nil,
        attendees: [Attendee],
        terms: Terms,
        tickets: [TicketSummary],
        event: RegisteredEvent,
        sessionId: String?,
        createdAt: Date,
        cancelledAt: Date?,
        cancellationReason: CancellationReason? = nil,
        sessionCancelled: Bool = false
    ) {
        self.id = id
        self.status = status
        self.total = total
        self.amountPaid = amountPaid
        self.balanceDue = balanceDue
        self.payBy = payBy
        self.holdExpiresAt = holdExpiresAt
        self.paymentMethod = paymentMethod
        self.payment = payment
        self.attendees = attendees
        self.terms = terms
        self.tickets = tickets
        self.event = event
        self.sessionId = sessionId
        self.createdAt = createdAt
        self.cancelledAt = cancelledAt
        self.cancellationReason = cancellationReason
        self.sessionCancelled = sessionCancelled
    }

    /// Por qué se canceló un registro (`RegistrationCancellationReason`).
    public enum CancellationReason: String, Hashable, Sendable {
        /// Lo canceló la persona, o alguien de su familia, desde la app.
        case user
        /// Lo canceló la iglesia desde el panel.
        case admin
        /// La iglesia canceló el evento.
        case eventCancelled = "event_cancelled"
        /// La iglesia canceló la función.
        case sessionCancelled = "session_cancelled"
        /// Un motivo que esta versión no conoce: se dice el texto general.
        case unknown

        public init(apiValue: String) {
            self = CancellationReason(rawValue: apiValue) ?? .unknown
        }
    }

    /// El registro como lo muestran las listas y los boletos.
    public var summary: MyRegistration {
        MyRegistration(
            id: id,
            status: status,
            balanceDue: balanceDue,
            event: event,
            tickets: tickets,
            payBy: payBy,
            holdExpiresAt: holdExpiresAt,
            sessionId: sessionId,
            attendees: attendees.map { MyRegistration.Attendee(personId: $0.personId, isActive: $0.isActive) },
            sessionCancelled: sessionCancelled
        )
    }
}

/// Pagar con tarjeta lo que falta de un registro apartado: el anticipo pendiente, el saldo, o el mismo pago
/// abierto otra vez.
public struct PayRequest: Hashable, Sendable {
    public let registrationId: MyRegistration.ID
    /// El saldo que vio la persona, en centavos. Si lo que se debe ahora es otro (cambió el precio, o entró un pago
    /// entretanto), la API contesta `priceChanged` con lo que se debe y no cobra.
    public let expectedBalanceDue: Int

    public init(registrationId: MyRegistration.ID, expectedBalanceDue: Int) {
        self.registrationId = registrationId
        self.expectedBalanceDue = expectedBalanceDue
    }
}

/// Lo que contestó la API a `payRegistration`.
public enum PayOutcome: Hashable, Sendable {
    /// El registro con su pago abierto (se cobra con `payment.clientSecret`), o ya confirmado.
    case registration(RegistrationDetails)
    /// Venció el apartado: hay que empezar el registro de nuevo.
    case holdExpired(message: String)
    /// Stripe no aceptó el cobro.
    case paymentFailed(declineCode: String?, message: String)
    /// Las reglas con que se hizo no aceptan tarjeta.
    case paymentMethodNotAllowed
    /// Lo que se debe ya no es lo que se vio (`expectedBalanceDue`): cambió el precio (el evento no lo conserva), o
    /// entró un pago entretanto (en la puerta). No se cobró nada. El total de ahora y lo que se debe ahora
    /// (`newBalanceDue`), en centavos; `newBalanceDue` puede faltar (una API anterior): entonces sale del registro.
    case priceChanged(newTotal: Int, newBalanceDue: Int?)
}

/// Lo que pasaría si se cancela ahora.
public struct CancellationQuote: Hashable, Sendable {
    public let allowed: Bool
    /// Por qué no se permite; `nil` si se permite.
    public let refusal: CancellationRefusal?
    /// Cuánto se devolvería, en centavos.
    public let refund: Int
    /// El porcentaje del escalón que aplica.
    public let refundPercent: Int

    public init(allowed: Bool, refusal: CancellationRefusal?, refund: Int, refundPercent: Int) {
        self.allowed = allowed
        self.refusal = refusal
        self.refund = refund
        self.refundPercent = refundPercent
    }
}

/// Por qué las reglas no permiten cancelar.
public enum CancellationRefusal: String, Hashable, Sendable {
    /// Solo la iglesia puede cancelarlo.
    case noRules = "no_rules"
    /// Ya pasó el plazo.
    case tooLate = "too_late"
    /// El evento ya empezó.
    case started
    /// Alguien del registro ya entró: solo la iglesia lo cancela.
    case checkedIn = "checked_in"
    /// El registro ya no está activo.
    case notActive = "not_active"
    case unknown

    public init(apiValue: String) {
        self = CancellationRefusal(rawValue: apiValue) ?? .unknown
    }
}

/// Lo que contestó la API al cancelar.
public enum CancellationOutcome: Hashable, Sendable {
    /// Cancelado: los lugares se liberan y los boletos se anulan. El reembolso pedido llega después.
    case cancelled(refund: Int, registration: RegistrationDetails)
    case notAllowed(CancellationRefusal)
}
