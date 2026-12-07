import Foundation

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
