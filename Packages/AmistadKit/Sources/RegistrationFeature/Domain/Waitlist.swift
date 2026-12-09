import AmistadCore
import Foundation

/// Un lugar de mi familia en la lista de espera de un evento (o de una función).
public struct WaitlistEntry: Identifiable, Hashable, Sendable {
    public enum Status: String, Hashable, Sendable {
        /// En la fila.
        case waiting
        /// Se le apartaron lugares hasta `offerExpiresAt`: se acepta registrándose con la entrada.
        case offered
        /// Se aceptó con un registro.
        case accepted
        /// La oferta venció sin aceptarse.
        case expired
        /// Mi familia salió de la lista.
        case left
        case unknown

        public init(apiValue: String) {
            self = Status(rawValue: apiValue) ?? .unknown
        }
    }

    public let id: String
    public let eventId: String
    public let sessionId: String?
    /// Lugares que se pidieron (y que se apartan al ofrecerse).
    public let partySize: Int
    public let status: Status
    /// El lugar en la fila (1 = el siguiente); solo mientras espera.
    public let position: Int?
    /// Hasta cuándo se guarda el lugar ofrecido.
    public let offerExpiresAt: Date?

    public init(
        id: String,
        eventId: String,
        sessionId: String?,
        partySize: Int,
        status: Status,
        position: Int?,
        offerExpiresAt: Date?
    ) {
        self.id = id
        self.eventId = eventId
        self.sessionId = sessionId
        self.partySize = partySize
        self.status = status
        self.position = position
        self.offerExpiresAt = offerExpiresAt
    }

    /// Sigue en la lista: esperando, o con un lugar ofrecido (aunque ya haya pasado su hora y la API todavía no
    /// la marque vencida).
    public var isActive: Bool {
        status == .waiting || status == .offered
    }

    /// Hay un lugar ofrecido que todavía se puede aceptar a la hora `now`.
    public func offerIsOpen(at now: Date) -> Bool {
        guard status == .offered, let offerExpiresAt else { return false }
        return offerExpiresAt > now
    }
}

/// Anotarme en la lista de espera.
public struct JoinWaitlistRequest: Hashable, Sendable {
    public let eventId: String
    /// La función llena, si el evento tiene funciones.
    public let sessionId: String?
    /// Cuántos lugares se piden.
    public let partySize: Int

    public init(eventId: String, sessionId: String?, partySize: Int) {
        self.eventId = eventId
        self.sessionId = sessionId
        self.partySize = partySize
    }
}

/// Lo que contesta la API al pedir entrar a la lista.
public enum JoinWaitlistOutcome: Hashable, Sendable {
    /// Ya estoy en la fila.
    case joined(WaitlistEntry)
    /// Mi familia ya tenía un lugar en esta lista.
    case alreadyOnWaitlist(entryId: String?)
    /// El registro no está abierto (cancelado, no abre, cerró, la función ya empezó): el texto lo dice.
    case eventNotOpen(message: String)
    /// Se pidieron más lugares de los que permite un registro.
    case partyTooLarge(maxPartySize: Int)
    /// No hay lista de espera para esto.
    case notAvailable(WaitlistUnavailable, message: String)
}

/// Por qué no se puede entrar a la lista.
public enum WaitlistUnavailable: String, Hashable, Sendable {
    /// El evento no tiene lista de espera.
    case disabled
    /// Todavía hay lugares: hay que registrarse.
    case placesAvailable = "places_available"
    /// La entrada ya no está esperando.
    case notWaiting = "not_waiting"
    /// Mi cuenta no tiene familia, y la lista es por familia.
    case noFamily = "no_family"
    case unknown

    public init(apiValue: String) {
        self = WaitlistUnavailable(rawValue: apiValue) ?? .unknown
    }
}

/// La lista de espera de mi familia. Todo con sesión.
public protocol WaitlistRepository: Sendable {
    /// Mis entradas vigentes (esperando u ofrecidas); solo las de un evento si se dice.
    func entries(eventId: String?) async throws -> [WaitlistEntry]
    func join(_ request: JoinWaitlistRequest) async throws -> JoinWaitlistOutcome
    /// Salir de la lista. Si había un lugar ofrecido, se libera.
    func leave(entryId: WaitlistEntry.ID) async throws -> WaitlistEntry
    /// El evento de una entrada y cuándo empieza cada función, para nombrarlos en «Mis eventos» (la entrada solo
    /// trae sus ids).
    func event(id: String) async throws -> WaitlistEvent
}

/// El evento de una entrada de la lista de espera, con la hora de cada función.
public struct WaitlistEvent: Hashable, Sendable {
    public let event: RegisteredEvent
    /// Cuándo empieza cada función, por id.
    public let sessionStarts: [String: Date]

    public init(event: RegisteredEvent, sessionStarts: [String: Date] = [:]) {
        self.event = event
        self.sessionStarts = sessionStarts
    }
}

/// Un lugar ofrecido de la lista de espera, para aceptarlo registrándose: la función y los lugares son los de
/// la oferta.
public struct WaitlistOffer: Hashable, Sendable {
    public let entryId: WaitlistEntry.ID
    public let sessionId: String?
    public let partySize: Int
    public let expiresAt: Date

    public init(entryId: WaitlistEntry.ID, sessionId: String?, partySize: Int, expiresAt: Date) {
        self.entryId = entryId
        self.sessionId = sessionId
        self.partySize = partySize
        self.expiresAt = expiresAt
    }

    /// La oferta de una entrada con lugar ofrecido.
    public init?(_ entry: WaitlistEntry) {
        guard entry.status == .offered, let expiresAt = entry.offerExpiresAt else { return nil }
        self.init(entryId: entry.id, sessionId: entry.sessionId, partySize: entry.partySize, expiresAt: expiresAt)
    }
}
