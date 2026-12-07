import Foundation

/// Texto en dos idiomas. El español siempre viene; el inglés es opcional.
public struct LocalizedText: Decodable, Hashable, Sendable {
    public let es: String
    public let en: String?

    public init(es: String, en: String? = nil) {
        self.es = es
        self.en = en
    }

    /// El texto en el idioma del teléfono; en español si no hay traducción.
    public var localized: String {
        if let en, !en.isEmpty, Locale.preferredLanguages.first?.hasPrefix("en") == true {
            return en
        }
        return es
    }
}

/// La hora de la iglesia. Las fechas de los eventos se leen en esta zona, no en la del teléfono.
public enum ChurchTime {
    public static let timeZone: TimeZone = TimeZone(identifier: "America/Monterrey") ?? .current

    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "es_MX")
        return calendar
    }
}

/// Un día del calendario (`YYYY-MM-DD`), sin hora ni zona: el escalar `Date` de la API.
public struct CalendarDay: Hashable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(iso: String) {
        let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    /// El día de la iglesia en que cae un instante.
    public init(_ date: Date) {
        let parts = ChurchTime.calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public var iso: String {
        String(format: "%04ld-%02ld-%02ld", year, month, day)
    }

    /// El mediodía de ese día en la iglesia, para darle formato.
    public var date: Date? {
        ChurchTime.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
}

extension CalendarDay: Comparable {
    public static func < (lhs: CalendarDay, rhs: CalendarDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

extension CalendarDay: Decodable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = CalendarDay(iso: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Día no reconocido: \(text)")
        }
        self = value
    }
}

public struct PageInfo: Decodable, Hashable, Sendable {
    public let endCursor: String?
    public let hasNextPage: Bool
}

/// Una página de una lista: `first` + `after` para pedir la siguiente.
public struct Page<Node: Decodable & Sendable>: Decodable, Sendable {
    public let nodes: [Node]
    public let pageInfo: PageInfo

    public init(nodes: [Node], pageInfo: PageInfo) {
        self.nodes = nodes
        self.pageInfo = pageInfo
    }
}

// Las listas cerradas de la API pueden crecer: un valor que esta versión no conoce se lee como `unknown`.

public enum MessageKind: String, Sendable {
    case message, worship, unknown
}

extension MessageKind: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MessageKind(rawValue: raw) ?? .unknown
    }
}

public enum EventStatus: String, Sendable {
    case draft, published, cancelled, unknown
}

extension EventStatus: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EventStatus(rawValue: raw) ?? .unknown
    }
}

public enum EventType: String, Sendable {
    case conference, course, gathering, outreach, simple, ticketed, unknown
}

extension EventType: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = EventType(rawValue: raw) ?? .unknown
    }
}

public enum GroupType: String, Sendable {
    case smallGroup = "small_group"
    case ministry
    case `class`
    case other
    case unknown
}

extension GroupType: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GroupType(rawValue: raw) ?? .unknown
    }
}

public enum RegistrationStatus: String, Sendable {
    case confirmed
    case pendingPayment = "pending_payment"
    case waitlisted
    case cancelled
    case expired
    case unknown
}

extension RegistrationStatus: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RegistrationStatus(rawValue: raw) ?? .unknown
    }
}

public enum TicketKind: String, Sendable {
    case ticket, pass, unknown
}

extension TicketKind: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketKind(rawValue: raw) ?? .unknown
    }
}

public enum TicketStatus: String, Sendable {
    case active, void, unknown
}

extension TicketStatus: Decodable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = TicketStatus(rawValue: raw) ?? .unknown
    }
}
