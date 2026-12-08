import AmistadCore
import Foundation

/// Los textos de Servidores que se arman con datos.
enum StaffText {
    /// «hace un momento», «hace 12 min», «hace 3 h», «hace 2 días».
    static func age(of date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "hace un momento" }
        if minutes < 60 { return "hace \(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return "hace \(hours) h" }
        let days = hours / 24
        return days == 1 ? "hace 1 día" : "hace \(days) días"
    }

    /// «sábado 12 de diciembre»: un día a media frase.
    static func dayInSentence(_ day: CalendarDay) -> String {
        guard let date = day.date else { return day.iso }
        return lowercasedFirst(Fmt.longDay(date))
    }

    /// «Sábado 12 de diciembre» o «Viernes 11 al domingo 13 de diciembre».
    static func dates(_ startsOn: CalendarDay, _ endsOn: CalendarDay) -> String {
        guard let start = startsOn.date else { return startsOn.iso }
        guard endsOn != startsOn, endsOn.date != nil else { return Fmt.longDay(start) }
        return "\(Fmt.longDay(start)) al \(dayInSentence(endsOn))"
    }

    /// «sábado 12 de diciembre, 6:00 p.m.»: un instante a media frase.
    static func momentInSentence(_ date: Date) -> String {
        lowercasedFirst(Fmt.dayAndTime(date))
    }

    /// «Función del sábado 12 de diciembre, 6:00 p.m. · Matutina».
    static func session(_ session: StaffSession) -> String {
        let name = session.title?.localized.trimmingCharacters(in: .whitespaces) ?? ""
        let when = "Función del \(momentInSentence(session.startsAt))"
        return name.isEmpty ? when : "\(when) · \(name)"
    }

    /// «1 persona», «5 personas».
    static func people(_ count: Int) -> String {
        count == 1 ? "1 persona" : "\(count) personas"
    }

    /// «1 registro», «240 registros».
    static func registrations(_ count: Int) -> String {
        count == 1 ? "1 registro" : "\(count) registros"
    }

    static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// Lo que se le dice a la persona cuando algo falla y no hay un texto propio.
    static func failure(_ error: AppError, doing what: String) -> String {
        switch error.code {
        case "permission_denied": return "Tu cuenta ya no tiene permiso para esto."
        case "not_found": return "No encontramos ese evento."
        default: return error.reason == .failed ? "No pudimos \(what). Inténtalo de nuevo." : error.message
        }
    }
}

extension StaffAccessRequest.Status {
    /// «Pendiente», «Aprobada»…
    var title: String {
        switch self {
        case .pending: "Pendiente"
        case .approved: "Aprobada"
        case .rejected: "Rechazada"
        case .cancelled: "Cancelada"
        case .unknown: "Sin estado"
        }
    }
}

extension StaffPaymentState {
    /// Cómo se dice el pago en la puerta: «Pagado», «Falta pagar $250»…
    func text(amountDueCents: Int) -> String {
        switch self {
        case .free: return "Sin costo"
        case .paid: return "Pagado"
        case .pending: return amountDueCents > 0 ? "Falta pagar \(Fmt.money(amountDueCents))" : "Pago pendiente"
        case .refunded: return "Reembolsado · puede entrar"
        case .unknown: return "Pago sin estado"
        }
    }

    /// Falta pagar: se resalta.
    var needsAttention: Bool { self == .pending }
}

extension RegistrationStatus {
    /// Un estado que no es el de siempre (confirmado o apartado), para decirlo junto al registro.
    var notice: String? {
        switch self {
        case .confirmed, .pendingPayment: nil
        case .cancelled: "Cancelado"
        case .expired: "Venció el apartado"
        case .waitlisted: "En lista de espera"
        case .unknown: "Sin estado"
        }
    }
}
