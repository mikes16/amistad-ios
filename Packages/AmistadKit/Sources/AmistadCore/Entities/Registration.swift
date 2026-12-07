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
    /// La función, si el evento tiene funciones.
    public let sessionId: String?
    /// Quiénes van. Vacía si la operación no las pidió (Inicio no las pide).
    public let attendees: [Attendee]

    public init(
        id: String,
        status: RegistrationStatus,
        balanceDue: Int,
        event: RegisteredEvent,
        tickets: [TicketSummary],
        payBy: Date? = nil,
        sessionId: String? = nil,
        attendees: [Attendee] = []
    ) {
        self.id = id
        self.status = status
        self.balanceDue = balanceDue
        self.event = event
        self.tickets = tickets
        self.payBy = payBy
        self.sessionId = sessionId
        self.attendees = attendees
    }

    public var activeTickets: [TicketSummary] {
        tickets.filter { $0.status == .active }
    }
}
