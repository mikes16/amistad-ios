import AmistadCore
import Foundation

extension Fmt {
    /// Cierra una frase con punto, sin doblarlo si ya termina en uno: «… antes del viernes 18 de diciembre,
    /// 6:00 p.m.» no lleva otro. Toda frase que puede terminar en una hora se cierra aquí.
    static func sentence(_ text: String) -> String {
        text.hasSuffix(".") ? text : text + "."
    }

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

extension String {
    /// «Quedan 2 lugares» a media frase: «quedan 2 lugares».
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
