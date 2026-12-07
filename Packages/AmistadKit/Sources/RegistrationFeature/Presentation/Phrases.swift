import AmistadCore
import Foundation

extension Fmt {
    /// «sábado 12 de diciembre, 6:00 p.m.»: un instante a media frase («Abre el …», «antes del …»).
    static func dayAndTimeInSentence(_ date: Date) -> String {
        let text = dayAndTime(date)
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// «sábado 12 de diciembre»: un día a media frase.
    static func longDayInSentence(_ date: Date) -> String {
        let text = longDay(date)
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
