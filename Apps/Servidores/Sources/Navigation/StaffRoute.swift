import AccountFeature
import AmistadCore
import StaffFeature
import SwiftUI

/// Las tres pestañas de Servidores.
enum StaffTab: Hashable {
    case today, events, me
}

/// Las pantallas a las que se llega navegando en Servidores. Las funcionalidades no las conocen: avisan con un
/// closure y la app decide qué ruta abrir.
enum StaffRoute: Hashable {
    /// Un evento, por su id: desde Hoy, Eventos, una notificación o un enlace (`/servidores/eventos/<id>`).
    case event(id: String)
    /// La lista de un evento, con buscar. Las funciones del evento (las que se conocen) son para nombrar la de cada
    /// registro.
    case roster(eventId: String, sessions: [StaffSession])
    /// Un registro de la lista (y cobrarle, con Taquilla).
    case registration(eventId: String, RosterRegistration, sessions: [StaffSession])
    /// Escanear en un evento (el turno, la cámara y marcar a mano). Con `admit`, un registro recién vendido en
    /// taquilla para marcar su entrada.
    case scan(eventId: String, admit: RosterRegistration? = nil)
    /// El historial del turno: lo marcado en este teléfono y su estado.
    case scanHistory(eventId: String)
    /// Vender en puerta (Taquilla), con las funciones del evento que ya se conocen (no se vuelven a pedir).
    case boxOffice(eventId: String, sessions: [StaffSession])
    /// Cobrar lo que le falta a un registro (Taquilla). Las funciones que se conocen, para saber el día de la del
    /// registro (una Taquilla de ese día también alcanza).
    case payment(eventId: String, RosterRegistration, sessions: [StaffSession])
    /// Los totales del evento (Totales).
    case totals(eventId: String)
    /// El equipo del evento (Coordinación).
    case team(eventId: String)
}

extension StaffRoute {
    /// El escáner o su historial: mantenimiento y versión no los tapan (se avisa arriba).
    var isScanner: Bool {
        switch self {
        case .scan, .scanHistory:
            return true
        case .event, .roster, .registration, .boxOffice, .payment, .totals, .team:
            return false
        }
    }
}

/// La pantalla de cada ruta, armada con los view models del contenedor.
struct StaffRouteView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.dismiss) private var dismiss
    let route: StaffRoute
    /// Abre otra ruta encima, en la misma pila.
    let push: (StaffRoute) -> Void

    var body: some View {
        switch route {
        case .event(let id):
            StaffEventScreen(
                model: container.makeEvent(id: id),
                openRoster: { push(.roster(eventId: id, sessions: $0)) },
                openScanner: { push(.scan(eventId: id)) },
                openBoxOffice: { push(.boxOffice(eventId: id, sessions: $0)) },
                openTotals: { push(.totals(eventId: id)) },
                openTeam: { push(.team(eventId: id)) }
            )
        case .roster(let eventId, let sessions):
            RosterScreen(model: container.makeRoster(eventId: eventId), open: { push(.registration(eventId: eventId, $0, sessions: sessions)) })
        case .registration(let eventId, let registration, let sessions):
            RosterEntryScreen(
                model: container.makeRosterEntry(eventId: eventId, registration: registration, sessions: sessions),
                refreshKey: container.rosterKey(eventId),
                collect: { push(.payment(eventId: eventId, $0, sessions: sessions)) }
            )
        case .scan(let eventId, let admit):
            ScannerScreen(
                model: container.makeScanner(eventId: eventId),
                openHistory: { push(.scanHistory(eventId: eventId)) },
                openRegistration: { push(.registration(eventId: eventId, $0, sessions: $1)) },
                makePayment: { container.makePayment(eventId: eventId, registration: $0, sessionDayId: $1) },
                admit: admit
            )
        case .scanHistory(let eventId):
            ScanHistoryScreen(model: container.makeScanHistory(eventId: eventId))
        case .boxOffice(let eventId, let sessions):
            BoxOfficeScreen(
                model: container.makeBoxOffice(eventId: eventId, sessions: sessions),
                canCheckIn: container.canCheckIn(eventId),
                admit: { push(.scan(eventId: eventId, admit: $0)) },
                openRoster: { push(.roster(eventId: eventId, sessions: $0)) }
            )
        case .payment(let eventId, let registration, let sessions):
            CollectPaymentScreen(model: container.makePayment(eventId: eventId, registration: registration, sessions: sessions)) { _ in
                dismiss()
            }
        case .totals(let eventId):
            TotalsScreen(model: container.makeTotals(eventId: eventId))
        case .team(let eventId):
            TeamScreen(model: container.makeTeam(eventId: eventId))
        }
    }
}

/// Una pila de navegación con rutas tipadas, la de cada pestaña.
struct StaffStack<Root: View>: View {
    @Binding var path: [StaffRoute]
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $path) {
            root()
                .navigationDestination(for: StaffRoute.self) { route in
                    StaffRouteView(route: route, push: { path.append($0) })
                }
        }
    }
}
