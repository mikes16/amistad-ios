import Foundation

/// Un evento completo: lo de su tarjeta más lo que trae su detalle. Lo pinta Eventos y lo usa el registro
/// (funciones, cupo, precios y formas de pago).
public struct Event: Identifiable, Hashable, Sendable {
    /// Lo que ya se ve en las listas: título, fechas, lugar y días.
    public let card: EventCard
    /// La descripción completa.
    public let description: LocalizedText?
    public let agenda: [AgendaItem]
    public let guests: [EventGuest]
    /// Funciones o sesiones, en orden. Sin funciones, el registro es al evento.
    public let sessions: [EventSession]
    public let rules: EventRules

    public init(
        card: EventCard,
        description: LocalizedText?,
        agenda: [AgendaItem],
        guests: [EventGuest],
        sessions: [EventSession],
        rules: EventRules
    ) {
        self.card = card
        self.description = description
        self.agenda = agenda
        self.guests = guests
        self.sessions = sessions
        self.rules = rules
    }

    public var id: EventCard.ID { card.id }

    public var isCancelled: Bool { card.status == .cancelled }

    /// Las funciones a las que todavía se puede uno registrar: ni canceladas ni ya empezadas.
    public func upcomingSessions(now: Date) -> [EventSession] {
        sessions.filter { !$0.isCancelled && $0.startsAt > now }
    }
}

/// Una función de una obra o una sesión de un curso.
public struct EventSession: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText?
    public let room: LocalizedText?
    public let startsAt: Date
    public let endsAt: Date?
    /// El día del evento al que pertenece.
    public let dayId: String?
    /// Cupo; `nil` sin límite.
    public let capacity: Int?
    /// Lugares que quedan; `nil` sin límite.
    public let available: Int?
    public let isCancelled: Bool

    public init(
        id: String,
        title: LocalizedText?,
        room: LocalizedText?,
        startsAt: Date,
        endsAt: Date?,
        dayId: String?,
        capacity: Int?,
        available: Int?,
        isCancelled: Bool
    ) {
        self.id = id
        self.title = title
        self.room = room
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.dayId = dayId
        self.capacity = capacity
        self.available = available
        self.isCancelled = isCancelled
    }

    /// Si quedan lugares.
    public var availability: Availability {
        if isCancelled { return .cancelled }
        return Availability(available: available)
    }
}

/// Cuántos lugares quedan, como se le dice a la persona: hay, quedan pocos o ya no hay.
public enum Availability: Hashable, Sendable {
    case open
    /// Quedan pocos: cuántos.
    case few(Int)
    case full
    case cancelled

    /// Desde cuántos lugares se avisa que quedan pocos.
    public static let fewPlaces = 10

    /// - Parameter available: lugares que quedan; `nil` sin límite.
    public init(available: Int?) {
        guard let available else {
            self = .open
            return
        }
        if available <= 0 {
            self = .full
        } else if available <= Self.fewPlaces {
            self = .few(available)
        } else {
            self = .open
        }
    }
}

/// Un renglón de la agenda de un congreso.
public struct AgendaItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let speaker: String?
    public let room: LocalizedText?
    /// La hora; `nil` mientras no se define.
    public let startsAt: Date?
    /// El día del evento.
    public let dayId: String?
    public let sort: Int

    public init(
        id: String,
        title: LocalizedText,
        speaker: String?,
        room: LocalizedText?,
        startsAt: Date?,
        dayId: String?,
        sort: Int
    ) {
        self.id = id
        self.title = title
        self.speaker = speaker
        self.room = room
        self.startsAt = startsAt
        self.dayId = dayId
        self.sort = sort
    }
}

/// Un invitado del evento.
public struct EventGuest: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// De dónde viene.
    public let from: String?
    public let photoUrl: String?
    public let sort: Int

    public init(id: String, name: String, from: String?, photoUrl: String?, sort: Int) {
        self.id = id
        self.name = name
        self.from = from
        self.photoUrl = photoUrl
        self.sort = sort
    }
}
