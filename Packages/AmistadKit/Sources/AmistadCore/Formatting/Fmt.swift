import Foundation

/// Fechas, horas y duraciones como las dice el design system: «Sábado 12 de diciembre», «6:00 p.m.», «42 min».
public enum Fmt {
    public static let locale = Locale(identifier: "es_MX")

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = ChurchTime.calendar
        formatter.timeZone = ChurchTime.timeZone
        formatter.dateFormat = format
        return formatter
    }

    /// «Sábado 12 de diciembre»
    public static func longDay(_ date: Date) -> String {
        formatter("EEEE d 'de' MMMM").string(from: date).capitalizedFirst
    }

    /// «Sábado»
    public static func weekday(_ date: Date) -> String {
        formatter("EEEE").string(from: date).capitalizedFirst
    }

    /// «Sáb»
    public static func shortWeekday(_ date: Date) -> String {
        clean(formatter("EEE").string(from: date))
    }

    /// «Dic»
    public static func shortMonth(_ date: Date) -> String {
        clean(formatter("MMM").string(from: date))
    }

    /// «12 mar 2017»: un día del calendario, corto y como se dice. Para la fecha de nacimiento.
    public static func shortDate(_ day: CalendarDay) -> String {
        guard let date = day.date else { return day.iso }
        let month = formatter("MMM").string(from: date).replacingOccurrences(of: ".", with: "")
        return "\(day.day) \(month) \(day.year)"
    }

    /// «6:00 p.m.»
    public static func time(_ date: Date) -> String {
        formatter("h:mm a").string(from: date)
    }

    /// «11:00 a.m.» a partir de la hora `HH:MM` de la API.
    public static func time(clock: String?) -> String? {
        guard let clock else { return nil }
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2,
              let date = ChurchTime.calendar.date(
                from: DateComponents(year: 2026, month: 1, day: 1, hour: parts[0], minute: parts[1])
              ) else {
            return nil
        }
        return time(date)
    }

    /// «11:00 a.m. y 1:30 p.m.»
    public static func times(of day: EventDay) -> String? {
        let all = [time(clock: day.startTime), time(clock: day.secondStartTime)].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: " y ")
    }

    /// «Dom · 11:00 a.m. y 1:30 p.m.»
    public static func dayLine(of event: EventCard) -> String {
        var parts: [String] = []
        if let date = event.startsOn.date {
            parts.append(shortWeekday(date))
        }
        if let first = event.days.first, let times = times(of: first) {
            parts.append(times)
        }
        if let place = event.location?.name.localized, !place.isEmpty {
            parts.append(place)
        }
        return parts.joined(separator: " · ")
    }

    /// «Faltan 2 h 40 min». `nil` si ya empezó.
    public static func countdown(to date: Date, now: Date = Date()) -> String? {
        let seconds = Int(date.timeIntervalSince(now))
        guard seconds > 0 else { return nil }
        let minutes = seconds / 60
        if minutes < 60 {
            return "Faltan \(max(minutes, 1)) min"
        }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0 ? "Faltan \(hours) h" : "Faltan \(hours) h \(rest) min"
        }
        let days = hours / 24
        return days == 1 ? "Falta 1 día" : "Faltan \(days) días"
    }

    /// «hace 2 días»
    public static func relative(_ date: Date, now: Date = Date()) -> String {
        #if canImport(Darwin)
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
        #else
        // Linux (solo pruebas): no existe RelativeDateTimeFormatter y Date.RelativeFormatStyle siempre
        // cuenta desde este momento; se recorre la fecha para que cuente desde `now`.
        var style = Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .wide)
        style.locale = locale
        return style.format(date.addingTimeInterval(Date().timeIntervalSince(now)))
        #endif
    }

    /// «42 min», «1 h 5 min»
    public static func duration(seconds: Int) -> String {
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        if minutes < 60 {
            return "\(minutes) min"
        }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: ".", with: "").capitalizedFirst
    }
}

extension String {
    var capitalizedFirst: String {
        self.prefix(1).uppercased() + self.dropFirst()
    }
}
