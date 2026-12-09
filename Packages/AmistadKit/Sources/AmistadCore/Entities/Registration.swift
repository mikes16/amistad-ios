import Foundation

public enum RegistrationStatus: String, Sendable {
    case confirmed
    case pendingPayment = "pending_payment"
    case waitlisted
    case cancelled
    case expired
    case unknown

    public init(apiValue: String) {
        self = RegistrationStatus(rawValue: apiValue) ?? .unknown
    }
}

public enum TicketKind: String, Sendable {
    case ticket, pass, unknown

    public init(apiValue: String) {
        self = TicketKind(rawValue: apiValue) ?? .unknown
    }
}

/// Cómo cuenta una entrada en un evento (`CheckinMode` de la API). Lo usan Registro (los boletos) y Servidores.
public enum CheckinMode: String, Hashable, Sendable {
    case singleUse = "single_use"
    case perSession = "per_session"
    case perDay = "per_day"
    case unknown

    public init(apiValue: String) {
        self = CheckinMode(rawValue: apiValue) ?? .unknown
    }
}

public enum TicketStatus: String, Sendable {
    case active, void, unknown

    public init(apiValue: String) {
        self = TicketStatus(rawValue: apiValue) ?? .unknown
    }
}

public struct RegisteredEvent: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let cancelled: Bool

    public init(id: String, title: LocalizedText, startsOn: CalendarDay, endsOn: CalendarDay, cancelled: Bool) {
        self.id = id
        self.title = title
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.cancelled = cancelled
    }
}

public struct TicketSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: TicketKind
    public let status: TicketStatus
    /// Código firmado que la app dibuja como QR.
    public let code: String
    public let sessionStartsAt: Date?

    public init(id: String, kind: TicketKind, status: TicketStatus, code: String, sessionStartsAt: Date?) {
        self.id = id
        self.kind = kind
        self.status = status
        self.code = code
        self.sessionStartsAt = sessionStartsAt
    }
}

/// Uno de mis registros a un evento, con sus boletos. Lo trae Inicio y lo muestran «Mis eventos» y Boletos.
public struct MyRegistration: Identifiable, Hashable, Sendable {
    /// Una persona del registro: quién es y si ocupa lugar.
    public struct Attendee: Hashable, Sendable {
        /// La persona de la familia; `nil` en un registro sin cuenta.
        public let personId: String?
        /// Ocupa un lugar. Deja de ocuparlo al cancelar, al vencer o si la iglesia la quita.
        public let isActive: Bool

        public init(personId: String?, isActive: Bool) {
            self.personId = personId
            self.isActive = isActive
        }
    }

    public let id: String
    public let status: RegistrationStatus
    /// Lo que falta por pagar, en centavos.
    public let balanceDue: Int
    public let event: RegisteredEvent
    public let tickets: [TicketSummary]
    /// Hasta cuándo se paga un apartado.
    public let payBy: Date?
    /// Hasta cuándo se guardan los lugares mientras se paga con tarjeta (minutos). `nil` si no hay apartado
    /// de tarjeta.
    public let holdExpiresAt: Date?
    /// La función, si el evento tiene funciones.
    public let sessionId: String?
    /// Quiénes van. Vacía si la operación no las pidió (Inicio no las pide).
    public let attendees: [Attendee]
    /// La iglesia ya canceló su función, aunque el registro todavía no esté cancelado (el servicio de la API lo cancela
    /// segundos después). Ya no se paga, no se cancela ni se usa.
    public let sessionCancelled: Bool

    public init(
        id: String,
        status: RegistrationStatus,
        balanceDue: Int,
        event: RegisteredEvent,
        tickets: [TicketSummary],
        payBy: Date? = nil,
        holdExpiresAt: Date? = nil,
        sessionId: String? = nil,
        attendees: [Attendee] = [],
        sessionCancelled: Bool = false
    ) {
        self.id = id
        self.status = status
        self.balanceDue = balanceDue
        self.event = event
        self.tickets = tickets
        self.payBy = payBy
        self.holdExpiresAt = holdExpiresAt
        self.sessionId = sessionId
        self.attendees = attendees
        self.sessionCancelled = sessionCancelled
    }

    /// La iglesia canceló su evento o su función: el registro ya no se usa ni se paga, aunque la API todavía no lo
    /// marque cancelado.
    public var cancelledByChurch: Bool {
        event.cancelled || sessionCancelled
    }

    public var activeTickets: [TicketSummary] {
        tickets.filter { $0.status == .active }
    }

    /// Lo que falta para pagar, en una frase corta, a la hora `now`: un apartado de tarjeta con su reloj
    /// («Termina tu pago · quedan 12 min», o que venció), un apartado con fecha límite («paga antes del …», o
    /// que venció) o solo que falta pagar. `nil` si no está pendiente de pago.
    public func paymentDue(at now: Date) -> PaymentDue? {
        guard status == .pendingPayment, !cancelledByChurch else { return nil }
        if let holdExpiresAt {
            return holdExpiresAt > now ? .cardHold(until: holdExpiresAt) : .cardHoldExpired
        }
        if let payBy {
            return payBy > now ? .payBy(payBy) : .payByPassed
        }
        return .unpaid
    }

    /// Qué le falta a un registro pendiente de pago.
    public enum PaymentDue: Hashable, Sendable {
        /// Apartado mientras se paga con tarjeta, hasta esa hora.
        case cardHold(until: Date)
        /// Venció el apartado de tarjeta (la API todavía no lo marca vencido).
        case cardHoldExpired
        /// Apartado que se paga antes de esa fecha.
        case payBy(Date)
        /// Ya pasó la fecha límite (la API todavía no lo marca vencido).
        case payByPassed
        /// Falta pagar, sin fecha.
        case unpaid
    }
}
