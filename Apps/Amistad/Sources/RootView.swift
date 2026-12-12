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

    // El cuerpo va por partes, cada una pequeña y con sus tipos a la vista: encadenado en una sola expresión, el
    // compilador de Xcode no alcanza a revisarlo a tiempo.
    var body: some View {
        tabs
            .modifier(ForegroundUpkeep(container: container))
            .modifier(NotificationListener(inbox: container.notifications.inbox, opened: opened))
            .modifier(reactions)
            .modifier(Presentations(container: container, presented: $presented))
    }

    // MARK: - Pestañas

    // Cada pestaña dibuja su icono según la elegida (contorno o relleno, `Image.tab`), así que `body` lee `tab` y la
    // raíz se vuelve a evaluar al cambiar de pestaña. No se pierde nada: las fábricas del contenedor no tienen efectos,
    // cada pantalla guarda su modelo en su `@State` y las imágenes de las pestañas se dibujan una sola vez.
    private var tabs: some View {
        TabView(selection: $tab) {
            homeTab
            eventsTab
            messagesTab
            // Con `features.groups` apagado, la pestaña no aparece.
            if container.isGroupsEnabled {
                groupsTab
            }
            moreTab
        }
    }

    private var homeTab: some View {
        RouteStack(path: $homePath) {
            HomeScreen(model: container.home, navigate: navigate) {
                ContinueWatchingShelf(model: container.continueWatching, open: { (destination: MessagesDestination) in
                    homePath.append(AppRoute(destination))
                })
            }
        }
        .tabItem { Label { Text("Inicio") } icon: { Image.tab(.home, selected: tab == .home) } }
        .tag(AppTab.home)
    }

    private var eventsTab: some View {
        RouteStack(path: $eventsPath) {
            EventsScreen(model: container.makeEvents(), open: { (event: EventCard) in eventsPath.append(.event(event)) })
        }
        .tabItem { Label { Text("Eventos") } icon: { Image.tab(.events, selected: tab == .events) } }
        .tag(AppTab.events)
    }

    private var messagesTab: some View {
        RouteStack(path: $messagesPath) {
            MessagesScreen(
                model: container.makeMessages(),
                continueWatching: container.continueWatching,
                open: { (destination: MessagesDestination) in messagesPath.append(AppRoute(destination)) }
            )
        }
        .tabItem { Label { Text("Mensajes") } icon: { Image.tab(.messages, selected: tab == .messages) } }
        .tag(AppTab.messages)
    }

    private var groupsTab: some View {
        RouteStack(path: $groupsPath) {
            GroupsScreen(model: container.makeGroups(), open: { (group: GroupSummary) in groupsPath.append(.group(group)) })
        }
        .tabItem { Label { Text("Grupos") } icon: { Image.tab(.groups, selected: tab == .groups) } }
        .tag(AppTab.groups)
    }

    private var moreTab: some View {
        RouteStack(path: $morePath) {
            MoreScreen<AppRoute>(
                model: container.makeMore(),
                accountRoute: .account,
                familyRoute: .family,
                myEventsRoute: .myEvents,
                myTicketsRoute: .myTickets,
                announcementsRoute: .announcements,
                notificationsRoute: .notificationSettings,
                makeSignIn: { container.makeSignIn() }
            )
        }
        .tabItem { Label { Text("Más") } icon: { Image.tab(.menu, selected: tab == .more) } }
        .tag(AppTab.more)
    }

    // MARK: - Lo que cambia

    /// Los grupos que se apagan, lo que esperaba a que se cerrara una hoja y los enlaces del sitio.
    private var reactions: RootReactions {
        RootReactions(
            isGroupsEnabled: container.isGroupsEnabled,
            isBusy: isBusy,
            groupsTurnedOff: {
                // Se apagaron los grupos con la pestaña a la vista: vuelve a Inicio.
                if tab == .groups {
                    tab = .home
                    groupsPath = []
                }
            },
            becameFree: {
                guard let destination = waiting else { return }
                waiting = nil
                // Si en lugar de completar el perfil salió de la cuenta, la notificación ya no se abre.
                if container.profile.isSignedIn {
                    show(destination)
                }
            },
            openURL: { (url: URL) in
                // Un enlace del sitio que abre la app (enlace universal, con el dominio asociado configurado): lo que
                // tiene pantalla en la app se abre donde dice `LinkTarget.placement`; lo demás no es de aquí (el
                // regreso del banco lo atiende Stripe).
                if let destination = AppLinks.appLink(for: url, site: container.siteURL, isSignedIn: container.session.isSignedIn) {
                    open(destination)
                }
            }
        )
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

/// Al volver al frente, el permiso de notificaciones. Y mis boletos guardados para abrir sin señal: al arrancar (una
/// vez), al volver al frente, al entrar o salir y cada vez que cambian mis registros, aunque no se abra «Mis boletos».
/// Una sola tarea, que se cancela si cambia lo que la pidió; `OfflineTickets` lleva uno solo a la vez. Cada entrada y
/// cada salida: los boletos guardados de una sesión que terminó se borran, y «Seguir viendo» (es del teléfono) también.
private struct ForegroundUpkeep: ViewModifier {
    let container: AppContainer
    @Environment(\.scenePhase) private var scenePhase
    /// Cuántas veces volvió al frente desde el fondo (no cuenta el arranque): vuelve a guardar mis boletos.
    @State private var returns = 0
    @State private var wasInBackground = false

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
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
            .task(id: container.ticketsKey + [returns]) {
                await container.keepTicketsCurrent()
            }
            .onChange(of: container.session.generation) {
                Task { await container.offlineTickets.sessionChanged() }
                Task { await container.watchHistory.sessionChanged() }
            }
    }
}

/// La notificación que se toca, también la que abrió la app antes de que la raíz se dibujara (`NotificationInbox`).
private struct NotificationListener: ViewModifier {
    let inbox: NotificationInbox
    let opened: (PushDestination) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { inbox.listen { (push: PushDestination) in opened(push) } }
            .onDisappear { inbox.stopListening() }
    }
}

/// Lo que la raíz atiende cuando cambia: los grupos que se apagan, una hoja que se cerró (lo que esperaba se abre) y
/// los enlaces del sitio que abren la app.
private struct RootReactions: ViewModifier {
    let isGroupsEnabled: Bool
    let isBusy: Bool
    let groupsTurnedOff: () -> Void
    let becameFree: () -> Void
    let openURL: (URL) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: isGroupsEnabled) { (_: Bool, isEnabled: Bool) in
                if !isEnabled { groupsTurnedOff() }
            }
            .onChange(of: isBusy) { (_: Bool, busy: Bool) in
                if !busy { becameFree() }
            }
            .onOpenURL { (url: URL) in openURL(url) }
    }
}

/// Lo que se presenta encima de la raíz, en orden: el aviso que abrió una notificación (en hoja, que «Completar
/// perfil» respeta), «Completar perfil», mantenimiento y versión (encima de todo, con «Mis boletos» guardados en hoja
/// encima de la compuerta) y la hoja de pago con tarjeta (se cierra si la sesión cambia).
private struct Presentations: ViewModifier {
    let container: AppContainer
    @Binding var presented: AppRoute?

    func body(content: Content) -> some View {
        content
            .gatedSheet(item: $presented) { (route: AppRoute) in
                RouteSheet(route: route, close: { presented = nil })
            }
            .accountGate(container.profile)
            .serviceGate(container.gate) {
                RouteSheet(route: .myTickets, close: { container.gate.closeSavedTickets() })
            }
            .stripeCardSheet(container.cardSheet as? StripeCardSheet, sessionGeneration: container.session.generation)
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
