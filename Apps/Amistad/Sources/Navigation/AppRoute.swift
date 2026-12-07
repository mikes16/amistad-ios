import AccountFeature
import AmistadCore
import AnnouncementsFeature
import EventsFeature
import SwiftUI

/// Las cinco pestañas de la barra inferior.
enum AppTab: Hashable {
    case home, events, messages, groups, more
}

/// Las pantallas a las que se llega navegando, en cualquier pestaña. Las funcionalidades no las conocen:
/// avisan con un closure y la app decide qué ruta abrir.
enum AppRoute: Hashable, Identifiable {
    /// El buzón de avisos.
    case announcements
    /// Un aviso que ya está en el buzón.
    case announcement(Announcement)
    /// Un aviso del que solo se sabe el id: llega de una notificación o de un enlace del sitio.
    case announcementID(Announcement.ID)
    /// Mis preferencias de notificación.
    case notificationSettings
    /// «Mis eventos».
    case myEvents
    /// Los boletos de un registro.
    case tickets(MyRegistration)
    /// El detalle de un evento.
    case event(EventCard)
    /// «Mi cuenta»: el perfil, cerrar sesión y borrar la cuenta.
    case account

    var id: Self { self }
}

/// La pantalla de cada ruta, armada con los view models del contenedor.
struct AppRouteView: View {
    @Environment(AppContainer.self) private var container
    let route: AppRoute
    /// Abre otra ruta encima, en la misma pila.
    let push: (AppRoute) -> Void

    var body: some View {
        switch route {
        case .announcements:
            AnnouncementsScreen(
                model: container.makeAnnouncements(),
                open: { push(.announcement($0)) },
                openSettings: { push(.notificationSettings) }
            )
        case .announcement(let announcement):
            AnnouncementDetailScreen(
                model: container.makeAnnouncementDetail(id: announcement.id, announcement: announcement)
            )
        case .announcementID(let id):
            AnnouncementDetailScreen(model: container.makeAnnouncementDetail(id: id, announcement: nil))
        case .notificationSettings:
            NotificationSettingsScreen(model: container.makeNotificationSettings())
        case .myEvents:
            MyEventsScreen(model: container.makeMyEvents(), open: { push(.tickets($0)) })
        case .tickets(let registration):
            TicketsScreen(model: container.makeTickets(registration))
        case .event(let event):
            EventDetailScreen(model: container.makeEventDetail(event))
        case .account:
            AccountScreen(model: container.makeAccount())
        }
    }
}

/// Una pila de navegación con rutas tipadas: la de cada pestaña y la de una hoja.
struct RouteStack<Root: View>: View {
    @Binding var path: [AppRoute]
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack(path: $path) {
            root()
                .navigationDestination(for: AppRoute.self) { route in
                    AppRouteView(route: route, push: { path.append($0) })
                }
        }
    }
}
