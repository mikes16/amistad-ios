import Foundation

// Las listas cerradas de la API pueden crecer: un valor que esta versión no conoce se lee como `unknown`.

public enum EventStatus: String, Sendable {
    case draft, published, cancelled, unknown

    public init(apiValue: String) {
        self = EventStatus(rawValue: apiValue) ?? .unknown
    }
}

public enum EventType: String, Sendable {
    case conference, course, gathering, outreach, simple, ticketed, unknown

    public init(apiValue: String) {
        self = EventType(rawValue: apiValue) ?? .unknown
    }
}

public struct CategoryRef: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: LocalizedText

    public init(id: String, name: LocalizedText) {
        self.id = id
        self.name = name
    }
}

public struct EventPlace: Hashable, Sendable {
    public let name: LocalizedText
    public let room: LocalizedText?
    public let address: String?
    public let mapsUrl: String?

    public init(name: LocalizedText, room: LocalizedText?, address: String?, mapsUrl: String?) {
        self.name = name
        self.room = room
        self.address = address
        self.mapsUrl = mapsUrl
    }
}

public struct EventDay: Identifiable, Hashable, Sendable {
    public let id: String
    public let date: CalendarDay
    /// `HH:MM`, hora de la iglesia.
    public let startTime: String?
    public let secondStartTime: String?
    public let endTime: String?
    public let isGeneralMeeting: Bool
    /// La nota del día. Solo la trae el detalle del evento.
    public let note: LocalizedText?

    public init(
        id: String,
        date: CalendarDay,
        startTime: String?,
        secondStartTime: String?,
        endTime: String?,
        isGeneralMeeting: Bool,
        note: LocalizedText? = nil
    ) {
        self.id = id
        self.date = date
        self.startTime = startTime
        self.secondStartTime = secondStartTime
        self.endTime = endTime
        self.isGeneralMeeting = isGeneralMeeting
        self.note = note
    }
}

/// Un evento como se ve en una lista o un estante. Lo usan Inicio y Eventos.
public struct EventCard: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let summary: LocalizedText?
    public let imageUrl: String?
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let status: EventStatus
    public let type: EventType
    public let category: CategoryRef
    public let location: EventPlace?
    public let days: [EventDay]

    public init(
        id: String,
        title: LocalizedText,
        summary: LocalizedText?,
        imageUrl: String?,
        startsOn: CalendarDay,
        endsOn: CalendarDay,
        status: EventStatus,
        type: EventType,
        category: CategoryRef,
        location: EventPlace?,
        days: [EventDay]
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.imageUrl = imageUrl
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.status = status
        self.type = type
        self.category = category
        self.location = location
        self.days = days
    }

    /// Es una reunión general (la de cada semana), no un evento especial.
    public var isGeneralMeeting: Bool {
        !days.isEmpty && days.allSatisfy(\.isGeneralMeeting)
    }

    /// «Dic»: el mes del mosaico de fecha.
    public var monthLabel: String? {
        startsOn.date.map(Fmt.shortMonth)
    }

    /// «Dom · 11:00 a.m. y 1:30 p.m. · Amistad Saltillo»: la línea de una fila de evento.
    public var dayLine: String {
        Fmt.dayLine(of: self)
    }
}
