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
    /// Lo que abrió una notificación o un enlace mientras «Completar perfil» tapaba la app o había otra hoja abierta
    /// (un registro, un pago). Espera a que se cierren: abrir algo antes quitaría la pantalla obligatoria, se
    /// empujaría debajo de la hoja sin verse, o la cerraría.
    @State private var waiting: AppLinks.Destination?
    /// Cuántas veces volvió al frente desde el fondo (no cuenta el arranque): vuelve a guardar mis boletos.
    @State private var returns = 0
    @State private var wasInBackground = false

    var body: some View {
        TabView(selection: $tab) {
            RouteStack(path: $homePath) {
                HomeScreen(model: container.home, navigate: navigate) {
                    ContinueWatchingShelf(model: container.continueWatching, open: { homePath.append(AppRoute($0)) })
                }
            }
            .tabItem { Label("Inicio", systemImage: "house") }
            .tag(AppTab.home)

            RouteStack(path: $eventsPath) {
                EventsScreen(model: container.makeEvents(), open: { eventsPath.append(.event($0)) })
            }
            .tabItem { Label("Eventos", systemImage: "calendar") }
            .tag(AppTab.events)

            RouteStack(path: $messagesPath) {
                MessagesScreen(
                    model: container.makeMessages(),
                    continueWatching: container.continueWatching,
                    open: { messagesPath.append(AppRoute($0)) }
                )
            }
            .tabItem { Label("Mensajes", systemImage: "play.rectangle") }
            .tag(AppTab.messages)

            // Con `features.groups` apagado, la pestaña no aparece.
            if container.isGroupsEnabled {
                RouteStack(path: $groupsPath) {
                    GroupsScreen(model: container.makeGroups(), open: { groupsPath.append(.group($0)) })
                }
                .tabItem { Label("Grupos", systemImage: "person.2") }
                .tag(AppTab.groups)
            }

            RouteStack(path: $morePath) {
                MoreScreen(
                    model: container.makeMore(),
                    accountRoute: AppRoute.account,
                    familyRoute: AppRoute.family,
                    announcementsRoute: AppRoute.announcements,
                    notificationsRoute: AppRoute.notificationSettings,
                    myEventsRoute: AppRoute.myEvents,
                    myTicketsRoute: AppRoute.myTickets,
                    makeSignIn: { container.makeSignIn() }
                )
            }
            .tabItem { Label("Más", systemImage: "line.3.horizontal") }
            .tag(AppTab.more)
        }
        // Se apagaron los grupos con la pestaña a la vista: vuelve a Inicio.
        .onChange(of: container.isGroupsEnabled) { _, isEnabled in
            if !isEnabled, tab == .groups {
                tab = .home
                groupsPath = []
            }
        }
        // La notificación que se toca, también la que abrió la app antes de que esta vista se dibujara.
        .onAppear { container.notifications.inbox.listen { opened($0) } }
        .onDisappear { container.notifications.inbox.stopListening() }
        .onChange(of: isBusy) { _, busy in
            guard !busy, let destination = waiting else { return }
            waiting = nil
            // Si en lugar de completar el perfil salió de la cuenta, la notificación ya no se abre.
            if container.profile.isSignedIn {
                show(destination)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await container.notifications.refreshPermission() }
            }
            if phase == .background {
                wasInBackground = true
            } else if phase == .active, wasInBackground {
                wasInBackground = false
                returns += 1
            }
        }
        // Al arrancar (una vez), al volver al frente, al entrar o salir y cada vez que cambian mis registros: mis
        // boletos se guardan para abrir sin señal, aunque no se abra «Mis boletos». Una sola tarea, que se cancela
        // si cambia lo que la pidió; `OfflineTickets` lleva uno solo a la vez.
        .task(id: container.ticketsKey + [returns]) {
            await container.keepTicketsCurrent()
        }
        // Cada entrada y cada salida: los boletos guardados de una sesión que terminó se borran.
        .onChange(of: container.session.generation) {
            Task { await container.offlineTickets.sessionChanged() }
            // «Seguir viendo» es del teléfono: al terminar una sesión se borra.
            Task { await container.watchHistory.sessionChanged() }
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
        // Mantenimiento y versión: encima de todo.
        .serviceGate(container.gate)
        // La hoja de pago con tarjeta, encima de lo que esté arriba; se cierra si la sesión cambia.
        .stripeCardSheet(container.cardSheet as? StripeCardSheet, sessionGeneration: container.session.generation)
    }

    /// Una notificación que se tocó.
    private func opened(_ push: PushDestination) {
        // «Se unió» o «salió» de mi familia: cambió fuera de la app, y con ella de quién son mis registros y boletos.
        if push.kind == .family, container.session.isSignedIn {
            container.familyChangedElsewhere()
        }
        if let destination = AppLinks.destination(for: push, site: container.siteURL, isSignedIn: container.session.isSignedIn) {
            open(destination)
        }
    }

    /// Lo que se tocó en Inicio: unas cosas se abren en su pila y otras llevan a otra pestaña.
    private func navigate(_ destination: HomeDestination) {
        switch destination {
        case .announcements:
            homePath.append(.announcements)
        case .myEvents:
            homePath.append(.myEvents)
        case .myTickets:
            homePath.append(.myTickets)
        case .tickets(let registration):
            homePath.append(.tickets(registration))
        case .registration(let registration):
            homePath.append(.registration(registration))
        case .event(let event):
            homePath.append(.event(event))
        case .allMessages:
            tab = .messages
        case .message(let message):
            homePath.append(.message(message, seriesId: nil))
        case .series(let id):
            homePath.append(.series(id: id))
        case .live(let videoId, let title):
            homePath.append(.live(videoId: videoId, title: title))
        case .allEvents:
            tab = .events
        case .allGroups:
            tab = .groups
        case .account:
            tab = .more
        case .link(let target):
            // Una pantalla de la app, donde dice `LinkTarget.placement`; una página, en el navegador.
            open(AppLinks.destination(target))
        }
    }

    /// «Completar perfil» tapa la app o hay una hoja abierta en la raíz: lo que llega espera.
    private var isBusy: Bool {
        container.profile.isCovering || container.profile.hasOpenSheet
    }

    private func open(_ destination: AppLinks.Destination) {
        switch destination {
        case .home, .sheet:
            if isBusy {
                waiting = destination
            } else {
                show(destination)
            }
        case .web(let url):
            openURL(url)
        }
    }

    /// Un evento, un registro, un boleto compartido, mi familia o una invitación a una familia se abren en la pila de
    /// Inicio (encima de lo que haya ahí), sin hoja de la raíz: así «Iniciar sesión» es la única hoja y lo que espera a
    /// la cuenta sigue solo. Un aviso, en la hoja. Solo se llama sin hojas abiertas (`isBusy`): no cierra la de nadie.
    private func show(_ destination: AppLinks.Destination) {
        switch destination {
        case .home(let route):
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
