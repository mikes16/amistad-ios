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
    /// Un registro de la lista, solo para ver.
    case registration(RosterRegistration, sessions: [StaffSession])
    /// Escanear en un evento (el turno, la cámara y marcar a mano).
    case scan(eventId: String)
    /// El historial del turno: lo marcado en este teléfono y su estado.
    case scanHistory(eventId: String)
}

/// La pantalla de cada ruta, armada con los view models del contenedor.
struct StaffRouteView: View {
    @Environment(AppContainer.self) private var container
    let route: StaffRoute
    /// Abre otra ruta encima, en la misma pila.
    let push: (StaffRoute) -> Void

    var body: some View {
        switch route {
        case .event(let id):
            StaffEventScreen(
                model: container.makeEvent(id: id),
                openRoster: { push(.roster(eventId: id, sessions: $0)) },
                openScanner: { push(.scan(eventId: id)) }
            )
        case .roster(let eventId, let sessions):
            RosterScreen(model: container.makeRoster(eventId: eventId), open: { push(.registration($0, sessions: sessions)) })
        case .registration(let registration, let sessions):
            RosterEntryScreen(model: container.makeRosterEntry(registration, sessions: sessions))
        case .scan(let eventId):
            ScannerScreen(
                model: container.makeScanner(eventId: eventId),
                openHistory: { push(.scanHistory(eventId: eventId)) },
                openRegistration: { push(.registration($0, sessions: $1)) }
            )
        case .scanHistory(let eventId):
            ScanHistoryScreen(model: container.makeScanHistory(eventId: eventId))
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
