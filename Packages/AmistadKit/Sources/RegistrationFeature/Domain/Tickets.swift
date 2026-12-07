import AmistadCore
import Foundation

/// Un boleto o pase mío: el código que se dibuja como QR en la entrada, quién entra con él y su estado.
public struct Ticket: Identifiable, Hashable, Sendable {
    /// Quien entra con el boleto.
    public struct Holder: Hashable, Sendable {
        /// La persona en el registro (las entradas se marcan por persona).
        public let attendeeId: String
        public let name: String
        /// La persona de la familia; `nil` si no tiene.
        public let personId: String?

        public init(attendeeId: String, name: String, personId: String?) {
            self.attendeeId = attendeeId
            self.name = name
            self.personId = personId
        }
    }

    /// Una entrada ya marcada con el boleto: una persona que entró.
    public struct Checkin: Identifiable, Hashable, Sendable {
        public let id: String
        /// Quién entró (`Holder.attendeeId`).
        public let attendeeId: String
        /// Cómo cuenta la entrada en este evento.
        public let mode: CheckinMode
        public let scannedAt: Date
        /// El día del evento, en modo `perDay`.
        public let dayId: String?
        /// La función, en modo `perSession`.
        public let sessionId: String?

        public init(id: String, attendeeId: String, mode: CheckinMode, scannedAt: Date, dayId: String?, sessionId: String?) {
            self.id = id
            self.attendeeId = attendeeId
            self.mode = mode
            self.scannedAt = scannedAt
            self.dayId = dayId
            self.sessionId = sessionId
        }
    }

    public let id: String
    /// Código firmado (`AMS1.<llave>.<aleatorio>.<firma>`): va en el QR.
    public let code: String
    /// Boleto por registro o pase por persona.
    public let kind: TicketKind
    public let status: TicketStatus
    public let holders: [Holder]
    public let checkins: [Checkin]
    public let registrationId: String
    public let sessionId: String?
    public let sessionStartsAt: Date?
    /// Llegó a mi cuenta por un enlace compartido (no es de mi familia).
    public let shared: Bool
    public let event: RegisteredEvent

    public init(
        id: String,
        code: String,
        kind: TicketKind,
        status: TicketStatus,
        holders: [Holder],
        checkins: [Checkin],
        registrationId: String,
        sessionId: String?,
        sessionStartsAt: Date?,
        shared: Bool,
        event: RegisteredEvent
    ) {
        self.id = id
        self.code = code
        self.kind = kind
        self.status = status
        self.holders = holders
        self.checkins = checkins
        self.registrationId = registrationId
        self.sessionId = sessionId
        self.sessionStartsAt = sessionStartsAt
        self.shared = shared
        self.event = event
    }

    /// El evento ya terminó (hora de la iglesia): un boleto guardado deja de servir.
    public func eventEnded(now: Date) -> Bool {
        event.endsOn < CalendarDay(now)
    }

    /// Quiénes del boleto ya entraron donde cuenta ahora, según el modo de entrada del evento (como lo cuenta
    /// la API en `staff-checkins.service.ts`):
    ///
    /// - `singleUse` (una función con boleto): una entrada por persona en todo el evento, sin función ni día.
    /// - `perSession`: por persona en cada función; cuenta la del boleto (sin función en el boleto, las de hoy).
    /// - `perDay` (un congreso): por persona cada día; cuentan las de hoy, en hora de la iglesia.
    ///
    /// Una entrada de un modo que la app no conoce no cuenta: el boleto no se da por usado.
    public func entry(now: Date) -> TicketEntry {
        let today = CalendarDay(now)
        let counted = checkins.filter { checkin in
            switch checkin.mode {
            case .singleUse: true
            case .perSession: sessionId.map { checkin.sessionId == $0 } ?? (CalendarDay(checkin.scannedAt) == today)
            case .perDay: CalendarDay(checkin.scannedAt) == today
            case .unknown: false
            }
        }
        let scope: TicketEntry.Scope = switch counted.first?.mode {
        case .perSession where sessionId != nil: .session
        case .perSession, .perDay: .today
        default: .event
        }
        let holders = Set(self.holders.map(\.attendeeId))
        let entered = Set(counted.map(\.attendeeId)).intersection(holders)
        return TicketEntry(scope: scope, entered: entered.count, total: holders.count, last: counted.map(\.scannedAt).max())
    }
}

/// Cómo cuenta una entrada en un evento (`CheckinMode` de la API).
public enum CheckinMode: String, Hashable, Sendable {
    case singleUse = "single_use"
    case perSession = "per_session"
    case perDay = "per_day"
    case unknown

    public init(apiValue: String) {
        self = CheckinMode(rawValue: apiValue) ?? .unknown
    }
}

/// Quiénes de un boleto ya entraron donde cuenta ahora (`Ticket.entry(now:)`).
public struct TicketEntry: Equatable, Sendable {
    /// Dónde cuentan las entradas.
    public enum Scope: Equatable, Sendable {
        /// Una sola vez en todo el evento.
        case event
        /// En la función del boleto.
        case session
        /// Hoy (cada día, o la función de hoy).
        case today
    }

    public let scope: Scope
    /// Cuántas personas del boleto ya entraron.
    public let entered: Int
    /// Cuántas entran con él.
    public let total: Int
    /// La última entrada que cuenta.
    public let last: Date?

    /// Ya entraron todos: no falta nadie por entrar.
    public var everyone: Bool {
        total > 0 && entered == total
    }
}

/// Un boleto que alguien compartió, como lo ve quien abre el enlace (sin cuenta).
public struct SharedTicket: Hashable, Sendable {
    public let code: String
    public let kind: TicketKind
    public let status: TicketStatus
    public let holderNames: [String]
    public let sessionStartsAt: Date?
    public let event: RegisteredEvent
    /// Hasta cuándo abre el enlace.
    public let expiresAt: Date
    /// Ya se guardó en una cuenta.
    public let claimed: Bool

    public init(
        code: String,
        kind: TicketKind,
        status: TicketStatus,
        holderNames: [String],
        sessionStartsAt: Date?,
        event: RegisteredEvent,
        expiresAt: Date,
        claimed: Bool
    ) {
        self.code = code
        self.kind = kind
        self.status = status
        self.holderNames = holderNames
        self.sessionStartsAt = sessionStartsAt
        self.event = event
        self.expiresAt = expiresAt
        self.claimed = claimed
    }
}

/// El enlace para compartir un boleto. La API lo da una sola vez: la app lo pasa a la hoja de compartir y no lo
/// guarda.
public struct TicketShareLink: Hashable, Sendable {
    public let url: URL
    public let expiresAt: Date

    public init(url: URL, expiresAt: Date) {
        self.url = url
        self.expiresAt = expiresAt
    }
}

/// Los boletos guardados en el teléfono, cuándo se guardaron y de qué cuenta son.
public struct SavedTickets: Hashable, Sendable {
    public let tickets: [Ticket]
    public let savedAt: Date
    /// La llave de la cuenta que los guardó (`SessionAccount.accountKey`): solo se entregan a esa cuenta.
    public let owner: String

    public init(tickets: [Ticket], savedAt: Date, owner: String) {
        self.tickets = tickets
        self.savedAt = savedAt
        self.owner = owner
    }
}

/// Mis boletos en la API. Todo con sesión, salvo `sharedTicket`.
public protocol TicketsRepository: Sendable {
    /// Mis boletos y pases activos (los de mi familia y los que guardé de un enlace), de eventos que no han
    /// terminado; con `includePast`, también los de eventos que ya terminaron.
    func tickets(includePast: Bool) async throws -> [Ticket]
    /// Un boleto mío, como está ahora (`not_found` si no es mío).
    func ticket(id: Ticket.ID) async throws -> Ticket
    /// Un enlace para mandar un boleto activo a alguien. La URL llega una sola vez.
    func share(ticketId: Ticket.ID) async throws -> TicketShareLink
    /// Público: el boleto de un enlace compartido (`not_found` si el enlace no existe o venció).
    func sharedTicket(token: String) async throws -> SharedTicket
    /// Guarda en mi cuenta el boleto de un enlace (un enlace, una cuenta).
    func claimSharedTicket(token: String) async throws -> Ticket
}

/// El pase de Apple Wallet de un boleto (`.pkpass`, firmado por la API), bajado con la sesión.
public protocol WalletPassRepository: Sendable {
    func applePass(ticketId: Ticket.ID) async throws -> Data
}

/// Donde se guardan los boletos para abrirlos sin señal. No sabe de sesiones: las reglas de qué se guarda, qué
/// se muestra y cuándo se borra son de `OfflineTickets`.
public protocol TicketStore: Sendable {
    /// Lo guardado; `nil` si no hay nada o no se entiende (y entonces lo quita).
    func load() async -> SavedTickets?
    func save(_ saved: SavedTickets) async
    /// Borra lo guardado. `true` si ya no queda nada que leer; `false` si no se pudo (se vuelve a intentar).
    func clear() async -> Bool
}
