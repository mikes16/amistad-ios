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

extension Fmt {
    /// «Daniel», «Daniel y Ana», «Daniel, Ana, Mateo y Emma».
    static func names(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        let rest = names.dropLast()
        return rest.isEmpty ? last : "\(rest.joined(separator: ", ")) y \(last)"
    }

    /// «Función del viernes 18 de diciembre, 6:00 p.m.»: la función de un boleto, con su día (dos boletos de
    /// funciones a la misma hora en días distintos no se ven iguales).
    static func session(_ startsAt: Date) -> String {
        "Función del \(dayAndTimeInSentence(startsAt))"
    }

    /// «Sábado 12 de diciembre» o «Viernes 23 al domingo 25 de octubre»: los días de un evento.
    static func eventDays(_ event: RegisteredEvent) -> String? {
        guard let start = event.startsOn.date else { return nil }
        guard event.endsOn != event.startsOn, let end = event.endsOn.date else { return longDay(start) }
        return "\(longDay(start)) al \(longDayInSentence(end))"
    }
}

extension String {
    /// «Quedan 2 lugares» a media frase: «quedan 2 lugares».
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
