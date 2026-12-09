import AmistadCore
import Foundation

/// Los textos de Familia que se arman con datos.
enum FamilyText {
    /// «9 años», «1 año», «Menos de 1 año».
    static func age(_ birthDate: CalendarDay, today: CalendarDay) -> String {
        switch birthDate.age(on: today) {
        case 0: "Menos de 1 año"
        case 1: "1 año"
        case let years: "\(years) años"
        }
    }

    /// «sábado 12 de diciembre»: un día a media frase.
    static func dayInSentence(_ date: Date) -> String {
        let text = Fmt.longDay(date)
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// «Invitación enviada · vence el sábado 12 de diciembre».
    static func invitationSent(expiresAt: Date) -> String {
        "Invitación enviada · vence el \(dayInSentence(expiresAt))"
    }

    /// «Daniel», «Daniel y Ana», «Daniel, Ana, Mateo y Emma».
    static func names(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        let rest = names.dropLast()
        return rest.isEmpty ? last : "\(rest.joined(separator: ", ")) y \(last)"
    }

    /// El nombre de pila: «Daniel» de «Daniel Ramírez».
    static func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    /// Cómo se elige un parentesco en el formulario.
    static func choice(_ relationship: FamilyMember.Relationship) -> String {
        switch relationship {
        case .spouse: "Cónyuge"
        case .child: "Hijo o hija"
        case .parent: "Papá o mamá"
        case .sibling: "Hermano o hermana"
        case .relative: "Otro familiar"
        case .other: "Otro"
        case .founder: "Quien creó la familia"
        case .unknown: "Otro parentesco"
        }
    }

    /// Lo que se le dice a la persona cuando algo falla y la API no dio un texto para ese caso.
    static func failure(_ error: AppError, doing what: String) -> String {
        error.codeMessage ?? (error.reason == .failed ? "No pudimos \(what). Inténtalo de nuevo." : error.message)
    }
}
