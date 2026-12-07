import AccountFeature
import AmistadCore
import AmistadDesign
import EventsFeature
import GroupsFeature
import HomeFeature
import MessagesFeature
import SwiftUI

/// La barra inferior del sistema con las cinco áreas de la app. Cada pestaña tiene su pila de rutas.
struct RootView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: AppTab = .home
    @State private var homePath: [AppRoute] = []
    @State private var eventsPath: [AppRoute] = []
    @State private var messagesPath: [AppRoute] = []
    @State private var groupsPath: [AppRoute] = []
    @State private var morePath: [AppRoute] = []
    /// Un aviso que abrió una notificación: va en una hoja, encima de la pestaña en la que esté la persona.
    @State private var presented: AppRoute?
    /// Lo que abrió una notificación o un enlace mientras «Completar perfil» tapaba la app. Espera a que el
    /// perfil quede completo y su pantalla termine de cerrarse: abrir algo antes quitaría la pantalla obligatoria.
    @State private var waiting: AppLinks.Destination?

    var body: some View {
        TabView(selection: $tab) {
            RouteStack(path: $homePath) {
                HomeScreen(model: container.home, navigate: navigate)
            }
            .tabItem { Label("Inicio", systemImage: "house") }
            .tag(AppTab.home)

            RouteStack(path: $eventsPath) {
                EventsScreen(model: container.makeEvents(), open: { eventsPath.append(.event($0)) })
            }
            .tabItem { Label("Eventos", systemImage: "calendar") }
            .tag(AppTab.events)

            RouteStack(path: $messagesPath) {
                MessagesScreen(model: container.makeMessages())
            }
            .tabItem { Label("Mensajes", systemImage: "play.rectangle") }
            .tag(AppTab.messages)

            RouteStack(path: $groupsPath) {
                GroupsScreen(model: container.makeGroups())
            }
            .tabItem { Label("Grupos", systemImage: "person.2") }
            .tag(AppTab.groups)

            RouteStack(path: $morePath) {
                MoreScreen(
                    model: container.makeMore(),
                    accountRoute: AppRoute.account,
                    announcementsRoute: AppRoute.announcements,
                    notificationsRoute: AppRoute.notificationSettings,
                    makeSignIn: { container.makeSignIn() }
                )
            }
            .tabItem { Label("Más", systemImage: "line.3.horizontal") }
            .tag(AppTab.more)
        }
        .onChange(of: container.notifications.opened) { _, push in
            guard let push else { return }
            if let destination = AppLinks.destination(
                for: push,
                site: container.siteURL,
                isSignedIn: container.session.isSignedIn
            ) {
                open(destination)
            }
            container.notifications.opened = nil
        }
        .onChange(of: container.profile.isCovering) { _, isCovering in
            guard !isCovering, let destination = waiting else { return }
            waiting = nil
            // Si en lugar de completar el perfil salió de la cuenta, la notificación ya no se abre.
            if container.profile.isSignedIn {
                show(destination)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await container.notifications.refreshPermission() }
                Task { await container.keepTicketsCurrent() }
            }
        }
        // Al arrancar, al entrar o salir y cada vez que cambian mis registros: mis boletos se guardan para abrir
        // sin señal, aunque no se abra «Mis boletos».
        .task(id: container.ticketsKey) {
            await container.keepTicketsCurrent()
        }
        // Cada entrada y cada salida: los boletos guardados de una sesión que terminó se borran.
        .onChange(of: container.session.generation) {
            Task { await container.offlineTickets.sessionChanged() }
        }
        // Un enlace del sitio que abre la app (enlace universal, con el dominio asociado configurado): lo que tiene
        // pantalla en la app se abre donde dice `LinkTarget.placement`; lo demás no es de aquí (el regreso del
        // banco lo atiende Stripe).
        .onOpenURL { url in
            if let destination = AppLinks.appLink(for: url, site: container.siteURL, isSignedIn: container.session.isSignedIn) {
                open(destination)
            }
        }
        // «Completar perfil» espera a que esta hoja termine de cerrarse.
        .gatedSheet(item: $presented) { route in
            RouteSheet(route: route, close: { presented = nil })
        }
        .accountGate(container.profile)
        // La hoja de pago con tarjeta, encima de lo que esté arriba; se cierra si la sesión cambia.
        .stripeCardSheet(container.cardSheet as? StripeCardSheet, sessionGeneration: container.session.generation)
    }

    /// Lo que se tocó en Inicio: unas cosas se abren en su pila y otras llevan a otra pestaña.
    private func navigate(_ destination: HomeDestination) {
        switch destination {
        case .announcements:
            homePath.append(.announcements)
        case .myEvents:
            homePath.append(.myEvents)
        case .tickets(let registration):
            homePath.append(.tickets(registration))
        case .registration(let registration):
            homePath.append(.registration(registration))
        case .event(let event):
            homePath.append(.event(event))
        case .allMessages:
            tab = .messages
        case .allEvents:
            tab = .events
        case .allGroups:
            tab = .groups
        case .account:
            tab = .more
        }
    }

    private func open(_ destination: AppLinks.Destination) {
        switch destination {
        case .home, .sheet:
            if container.profile.isCovering {
                waiting = destination
            } else {
                show(destination)
            }
        case .web(let url):
            openURL(url)
        }
    }

    /// Un evento, un registro o un boleto compartido se abren en la pila de Inicio (encima de lo que haya ahí),
    /// sin hoja de la raíz: así «Iniciar sesión» es la única hoja y lo que espera a la cuenta sigue solo. Un aviso,
    /// en la hoja.
    private func show(_ destination: AppLinks.Destination) {
        switch destination {
        case .home(let route):
            presented = nil
            tab = .home
            homePath.append(route)
        case .sheet(let route):
            presented = route
        case .web(let url):
            openURL(url)
        }
    }
}

/// Una ruta abierta en hoja, con su propia pila y el botón «Cerrar».
private struct RouteSheet: View {
    let route: AppRoute
    let close: () -> Void
    @State private var path: [AppRoute] = []

    var body: some View {
        RouteStack(path: $path) {
            AppRouteView(route: route, push: { path.append($0) })
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cerrar", action: close)
                    }
                }
        }
    }
}

#Preview {
    RootView()
        .environment(AppContainer.preview)
        .amistadTheme(.amistad)
}
