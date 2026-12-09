import AccountFeature
import AmistadCore
import AnnouncementsFeature
import EventsFeature
import FamilyFeature
import GroupsFeature
import MessagesFeature
import RegistrationFeature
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
    /// Un registro mío: de «Mis eventos» o de «Ver mi registro» en un evento.
    case registration(MyRegistration)
    /// Un registro del que solo se sabe el id: el que se acaba de hacer.
    case registrationID(MyRegistration.ID)
    /// Los boletos de un registro.
    case tickets(MyRegistration)
    /// Mis boletos, de todos mis eventos.
    case myTickets
    /// Un boleto a pantalla completa.
    case ticket(Ticket)
    /// Un boleto que alguien compartió: llega de un enlace (`/boleto/<token>`).
    case sharedTicket(token: String)
    /// El detalle de un evento.
    case event(EventCard)
    /// Un evento del que solo se sabe el id: llega de una notificación o de un enlace del sitio.
    case eventID(EventCard.ID)
    /// «Mi cuenta»: el perfil, cerrar sesión y borrar la cuenta.
    case account
    /// Un mensaje, en el reproductor de la app; desde una serie, con la serie.
    case message(MessageSummary, seriesId: String?)
    /// Una serie con sus episodios.
    case series(id: String)
    /// Las series.
    case seriesList
    /// La reunión en vivo, en el reproductor de la app.
    case live(videoId: String, title: String)
    /// Un grupo del directorio, con «Quiero unirme».
    case group(GroupSummary)
    /// «Mi familia»: desde «Más» o desde una notificación de familia.
    case family
    /// «¿Eres tú?»: una invitación a una familia, abierta desde su enlace (`/familia/invitacion/<token>`). El token
    /// vive solo en la ruta: no se guarda.
    case familyInvitation(token: String)

    /// La ruta de lo que se abre desde Mensajes.
    init(_ destination: MessagesDestination) {
        switch destination {
        case .message(let message, let seriesId): self = .message(message, seriesId: seriesId)
        case .series(let id): self = .series(id: id)
        case .seriesList: self = .seriesList
        }
    }

    var id: Self { self }
}

/// La pantalla de cada ruta, armada con los view models del contenedor.
struct AppRouteView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.openURL) private var openURL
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
                model: container.makeAnnouncementDetail(id: announcement.id, announcement: announcement),
                open: open
            )
        case .announcementID(let id):
            AnnouncementDetailScreen(model: container.makeAnnouncementDetail(id: id, announcement: nil), open: open)
        case .notificationSettings:
            NotificationSettingsScreen(model: container.makeNotificationSettings())
        case .myEvents:
            MyEventsScreen(
                model: container.makeMyEvents(),
                open: { push(.registration($0)) },
                openEvent: { push(.eventID($0)) },
                openTickets: { push(.myTickets) }
            )
        case .registration(let registration):
            RegistrationDetailScreen(
                model: container.makeRegistrationDetail(id: registration.id, registration: registration),
                openTickets: { push(.tickets($0)) }
            )
        case .registrationID(let id):
            RegistrationDetailScreen(
                model: container.makeRegistrationDetail(id: id, registration: nil),
                openTickets: { push(.tickets($0)) }
            )
        case .tickets(let registration):
            TicketsScreen(model: container.makeTickets(.registration(registration.id)), open: { push(.ticket($0)) })
        case .myTickets:
            TicketsScreen(model: container.makeTickets(.all), open: { push(.ticket($0)) })
        case .ticket(let ticket):
            TicketScreen(model: container.makeTicket(ticket))
        case .sharedTicket(let token):
            SharedTicketSlot(model: container.makeSharedTicket(token: token), openTickets: { push(.myTickets) })
        case .event(let event):
            // Eventos deja el hueco de registro al pie; lo llena Registro.
            EventDetailScreen(model: container.makeEventDetail(event)) { loaded in
                EventRegistrationSlot(event: loaded, model: container.makeRegistrationBar(loaded), push: push)
            }
        case .eventID(let id):
            EventDetailScreen(model: container.makeEventDetail(id: id)) { loaded in
                EventRegistrationSlot(event: loaded, model: container.makeRegistrationBar(loaded), push: push)
            }
        case .account:
            AccountScreen(model: container.makeAccount())
        case .message(let message, let seriesId):
            // Mensajes deja el hueco del reproductor; lo llena la app con la librería.
            MessageScreen(model: container.makeMessage(message, seriesId: seriesId), open: { push(AppRoute($0)) }) { request, events in
                YouTubePlayerSlot(request: request, events: events)
            }
        case .live(let videoId, let title):
            MessageScreen(model: container.makeLive(videoId: videoId, title: title), open: { push(AppRoute($0)) }) { request, events in
                YouTubePlayerSlot(request: request, events: events)
            }
        case .series(let id):
            SeriesScreen(model: container.makeSeries(id: id), open: { push(AppRoute($0)) })
        case .seriesList:
            SeriesListScreen(model: container.makeSeriesList(), open: { push(AppRoute($0)) })
        case .group(let group):
            // «Entrar» es de Cuenta: las hojas de «Quiero unirme» las pone la app.
            GroupDetailSlot(model: container.makeGroupDetail(group))
        case .family:
            // Lo que impide quitar a alguien se abre en la misma pila: su registro, o «Mis eventos».
            FamilyScreen(
                model: container.makeFamily(),
                openRegistration: { push(.registrationID($0)) },
                openMyEvents: { push(.myEvents) }
            )
        case .familyInvitation(let token):
            // «Entrar» es de Cuenta: la hoja la pone la app.
            FamilyInvitationSlot(
                model: container.makeFamilyInvitation(token: token),
                openFamily: { push(.family) },
                openMyEvents: { push(.myEvents) }
            )
        }
    }
}

extension AppRouteView {
    /// Lo que se tocó dentro de una pantalla (un enlace, «Ver el evento»): en la misma pila si la app lo tiene, si no
    /// en el navegador.
    func open(_ target: LinkTarget) {
        if let route = AppLinks.route(for: target) {
            push(route)
        } else if case .web(let url) = target {
            openURL(url)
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
