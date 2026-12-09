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
        default: return error.codeMessage ?? (error.reason == .failed ? "No pudimos \(what). Inténtalo de nuevo." : error.message)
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

/// Algo que decir sobre la lista guardada de un evento.
public struct RosterNotice: Equatable, Sendable {
    public let text: String
    public let isWarning: Bool

    public init(text: String, isWarning: Bool) {
        self.text = text
        self.isWarning = isWarning
    }
}

/// Lo que se dice de la lista guardada, igual en la pantalla del evento y en la de la lista.
enum RosterText {
    /// Una lista de más de una hora se avisa como vieja.
    static let staleAfter: TimeInterval = 60 * 60

    /// «Lista de hace 12 min».
    static func age(_ roster: StoredRoster?, at date: Date) -> String? {
        roster.map { "Lista de \(StaffText.age(of: $0.syncedAt, now: date))" }
    }

    /// La guardada sigue sirviendo, pero hay que bajarla completa otra vez (`OfflineRosters.needsRenewal`).
    static let renewal = "La lista guardada sigue sirviendo, pero el servidor pidió bajarla completa otra vez: se vuelve a intentar en la siguiente actualización."

    /// Que se está bajando, sin red, que falló, que no se pudo guardar, que ya no hay permiso, que es vieja o que está
    /// pendiente de renovarse completa (`renewing`).
    static func notice(
        roster: StoredRoster?,
        status: OfflineRosters.Status?,
        isSyncing: Bool,
        downloading: RosterDownload?,
        renewing: Bool = false,
        at date: Date
    ) -> RosterNotice? {
        if renewing, roster != nil, status != .noPermission {
            if isSyncing {
                return RosterNotice(text: "Bajando la lista completa otra vez… Mientras tanto sirve la guardada.", isWarning: false)
            }
            switch status {
            case .offline: return RosterNotice(text: "Sin conexión. \(renewal)", isWarning: true)
            case .failed(let error): return RosterNotice(text: "\(StaffText.failure(error, doing: "bajar la lista")) \(renewal)", isWarning: true)
            default: return RosterNotice(text: renewal, isWarning: true)
            }
        }
        if isSyncing, roster == nil {
            let count = downloading?.count ?? 0
            let text: String
            if let total = downloading?.total, total > 0 {
                text = "Descargando la lista… \(min(count, total)) de \(StaffText.registrations(total))."
            } else {
                text = count > 0 ? "Descargando la lista… \(StaffText.registrations(count))." : "Descargando la lista…"
            }
            return RosterNotice(text: text, isWarning: false)
        }
        let isStale = roster.map { date.timeIntervalSince($0.syncedAt) > staleAfter } ?? false
        let stale = "La lista tiene más de una hora: puede faltar quien se registró o pagó después."
        switch status {
        case .noPermission:
            return RosterNotice(text: "Ya no tienes el permiso de Entrada en este evento. La lista guardada se borró.", isWarning: true)
        case .offline:
            guard roster != nil else {
                return RosterNotice(text: "Sin conexión y sin lista guardada. Conéctate para descargarla.", isWarning: true)
            }
            return RosterNotice(text: isStale ? "Sin conexión. \(stale)" : "Sin conexión: usas la lista guardada.", isWarning: true)
        case .failed(let error):
            let what = StaffText.failure(error, doing: "actualizar la lista")
            guard roster != nil else { return RosterNotice(text: what, isWarning: true) }
            return RosterNotice(text: isStale ? "\(what) \(stale)" : "\(what) Usas la lista guardada.", isWarning: true)
        case .notSaved:
            let what = "No pudimos guardar la lista en el teléfono. Revisa que haya espacio libre."
            return RosterNotice(text: roster == nil ? what : "\(what) Usas la que ya tenías.", isWarning: true)
        case .synced, .sessionChanged, nil:
            return isStale ? RosterNotice(text: stale, isWarning: true) : nil
        }
    }
}
