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
    public let id: String
    public let status: RegistrationStatus
    /// Lo que falta por pagar, en centavos.
    public let balanceDue: Int
    public let event: RegisteredEvent
    public let tickets: [TicketSummary]

    public init(id: String, status: RegistrationStatus, balanceDue: Int, event: RegisteredEvent, tickets: [TicketSummary]) {
        self.id = id
        self.status = status
        self.balanceDue = balanceDue
        self.event = event
        self.tickets = tickets
    }

    public var activeTickets: [TicketSummary] {
        tickets.filter { $0.status == .active }
    }
}
