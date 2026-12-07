import AmistadCore
import Foundation
import Observation

/// Mis registros próximos, con la entrada a sus boletos.
@MainActor
@Observable
public final class MyEventsViewModel {
    private let registrations: @MainActor () -> [MyRegistration]

    /// - Parameter registrations: mis registros como los tiene Inicio ahora. Se leen cada vez, así la lista
    ///   cambia si Inicio vuelve a cargar (por ejemplo, al cerrar sesión).
    public init(registrations: @escaping @MainActor () -> [MyRegistration]) {
        self.registrations = registrations
    }

    /// La lista, o vacía si todavía no tengo eventos.
    public var state: ViewState<[MyEventRow]> {
        let rows = registrations().map(MyEventRow.init)
        return rows.isEmpty ? .empty : .loaded(rows)
    }
}

/// Un registro en «Mis eventos».
public struct MyEventRow: Identifiable, Equatable, Sendable {
    public let registration: MyRegistration
    public let month: String?
    public let day: String
    public let title: String
    /// El estado del registro; `nil` si la API mandó uno que la app no conoce.
    public let badge: Badge?

    public var id: MyRegistration.ID { registration.id }

    /// Una etiqueta de estado.
    public struct Badge: Equatable, Sendable {
        public enum Tone: Sendable {
            case neutral, success, warning
        }

        public let text: String
        public let tone: Tone
    }

    init(_ registration: MyRegistration) {
        self.registration = registration
        month = registration.event.startsOn.date.map(Fmt.shortMonth)
        day = String(registration.event.startsOn.day)
        title = registration.event.title.localized
        badge = Self.badge(for: registration)
    }

    private static func badge(for registration: MyRegistration) -> Badge? {
        if registration.event.cancelled {
            return Badge(text: "Evento cancelado", tone: .warning)
        }
        switch registration.status {
        case .confirmed: return Badge(text: "Confirmado", tone: .success)
        case .pendingPayment: return Badge(text: "Pago pendiente", tone: .warning)
        case .waitlisted: return Badge(text: "Lista de espera", tone: .neutral)
        case .cancelled: return Badge(text: "Cancelado", tone: .neutral)
        case .expired: return Badge(text: "Vencido", tone: .neutral)
        case .unknown: return nil
        }
    }
}
