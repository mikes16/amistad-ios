import AccountFeature
import AmistadCore
import AmistadDesign
import StaffFeature
import SwiftUI

@main
struct ServidoresApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appDelegate.container)
                .amistadTheme(.servidores, dark: true)
        }
    }
}

/// Servidores: la app de quienes reciben a la gente en la entrada.
///
/// Sin sesión, sin permisos, mientras carga o si falló, la entrada (`StaffEntryScreen`). Con permisos, tres pestañas:
/// Hoy, Eventos y Yo («Mi cuenta»), cada una con su pila de rutas (`StaffRoute`). Mis permisos se vuelven a pedir al
/// abrir, al cambiar la sesión, al volver al frente y al volver la red; si se quitaron, la app regresa a la entrada y
/// se borran las listas de esos eventos. Sin red entra con los permisos guardados y lo dice arriba.
///
/// Todo view model que arma el contenedor cae en un `@State`: el de su pantalla o el de un slot de la app
/// (`StaffSignInSlot`). Ninguno vive solo en este `body`: cada redibujo haría otro.
struct RootView: View {
    @Environment(AppContainer.self) private var container
    @Environment(\.openURL) private var openURL

    @State private var tab: StaffTab = .today
    @State private var todayPath: [StaffRoute] = []
    @State private var eventsPath: [StaffRoute] = []
    /// Se confirma descartar lo de otra cuenta (lo que se confirmó, para no descartar otra cosa).
    @State private var confirmingDiscard: OthersPendingViewModel.Discardable?
    /// Lo que abrió una notificación o un enlace antes de tener la app a la vista (sin sesión, cargando o con
    /// «Completar perfil» encima): espera.
    @State private var waiting: StaffLinks.Destination?
    /// Si hay red: al volver, se vuelven a pedir mis permisos.
    @State private var network = NetworkWatch()

    // El cuerpo va por partes, cada una pequeña y con sus tipos a la vista: encadenado en una sola expresión, el
    // compilador de Xcode no alcanza a revisarlo a tiempo.
    var body: some View {
        screen
            .modifier(StaffUpkeep(container: container, sessionChanged: {
                todayPath = []
                eventsPath = []
            }))
            .modifier(NetworkFollow(container: container, isOnline: network.isOnline))
            .modifier(StaffLinksListener(
                inbox: container.notifications.inbox,
                site: container.siteURL,
                arrived: { (push: PushDestination) in Task { await container.entry.notificationArrived(push) } },
                open: open
            ))
            .modifier(WhenReady(isReady: isReady, becameReady: showWaiting))
            .accountGate(container.profile)
            // Mantenimiento y versión no tapan lo que funciona sin red (lo decide la entrada): se avisa arriba.
            .serviceGate(container.gate, keepsWorking: container.entry.worksWithoutServer)
    }

    /// Con permisos, las pestañas; sin sesión, sin permisos, cargando o si falló, la entrada.
    @ViewBuilder
    private var screen: some View {
        if container.entry.stage == .ready {
            tabs
        } else {
            entry
        }
    }

    private var entry: some View {
        NavigationStack {
            StaffEntryScreen(model: container.entry) {
                StaffSignInSlot(model: container.makeSignIn())
            } account: {
                AccountScreen(model: container.makeAccount())
            }
        }
    }

    // MARK: - Pestañas

    // Cada pestaña dibuja su icono según la elegida (contorno o relleno, `Image.tab`), así que `body` lee `tab` y la
    // raíz se vuelve a evaluar al cambiar de pestaña. No se pierde nada: las fábricas del contenedor no tienen efectos,
    // cada pantalla guarda su modelo en su `@State` y las imágenes de las pestañas se dibujan una sola vez.
    private var tabs: some View {
        TabView(selection: $tab) {
            todayTab
            eventsTab
            meTab
        }
        .modifier(OthersDiscardDialog(others: container.others, confirming: $confirmingDiscard))
        .safeAreaInset(edge: .top, spacing: 0) {
            topNotices
        }
    }

    private var todayTab: some View {
        StaffStack(path: $todayPath) {
            TodayScreen(model: container.makeToday(), open: { (eventId: String) in todayPath.append(.event(id: eventId)) })
        }
        .tabItem { Label { Text("Hoy") } icon: { Image.tab(.sun, selected: tab == .today) } }
        .tag(StaffTab.today)
    }

    private var eventsTab: some View {
        StaffStack(path: $eventsPath) {
            StaffEventsScreen(model: container.makeEvents(), open: { (eventId: String) in eventsPath.append(.event(id: eventId)) })
        }
        .tabItem { Label { Text("Eventos") } icon: { Image.tab(.events, selected: tab == .events) } }
        .tag(StaffTab.events)
    }

    private var meTab: some View {
        NavigationStack {
            // Un cobro sin confirmar lleva a su evento, en «Hoy».
            AccountScreen(model: container.makeAccount(), openReview: { (eventId: String) in
                tab = .today
                todayPath.append(.event(id: eventId))
            })
        }
        .tabItem { Label { Text("Yo") } icon: { Image.tab(.person, selected: tab == .me) } }
        .tag(StaffTab.me)
    }

    /// Los avisos de arriba de las pestañas.
    private var topNotices: some View {
        VStack(spacing: Space.s6) {
            // Sin respuesta del servidor: se entró con lo guardado.
            if let notice = container.entry.offlineNotice {
                Banner(notice, tone: .warning)
            }
            // Entradas de otra cuenta en este teléfono: esperan a su cuenta.
            if let others = container.othersUnsentNotice {
                Banner(others, tone: .info)
            }
            // Pasados 30 días sin que esa cuenta entre: se puede descartar, a mano y confirmado.
            if let discardable = container.others.discardable {
                Button(OthersPendingViewModel.button) { confirmingDiscard = discardable }
                    .buttonStyle(AmistadButtonStyle(.outline, height: .small, fullWidth: true))
                    .disabled(container.others.isDiscarding)
            }
        }
        .padding(.horizontal, Space.s14)
        .padding(.bottom, Space.s6)
    }

    /// Lo que abrió una notificación o un enlace y esperaba, ya con la app a la vista.
    private func showWaiting() {
        guard let destination = waiting else { return }
        waiting = nil
        show(destination)
    }

    /// La app está a la vista: con permisos y sin «Completar perfil» encima.
    private var isReady: Bool {
        container.entry.stage == .ready && !container.profile.isCovering && !container.profile.hasOpenSheet
    }

    private func open(_ destination: StaffLinks.Destination) {
        if case .web(let url) = destination {
            openURL(url)
        } else if isReady {
            show(destination)
        } else {
            waiting = destination
        }
    }

    /// Un evento se abre en la pila de «Hoy» (encima de lo que haya ahí), sin hoja.
    private func show(_ destination: StaffLinks.Destination) {
        switch destination {
        case .home:
            tab = .today
        case .today(let route):
            tab = .today
            todayPath.append(route)
        case .web(let url):
            openURL(url)
        }
    }
}

/// Lo que se hace al cambiar la sesión y al ir y volver del fondo: mis permisos, lo guardado de cada sesión, las
/// entradas sin subir (cada dos minutos mientras la app está abierta) y lo pendiente de otra cuenta.
private struct StaffUpkeep: ViewModifier {
    let container: AppContainer
    /// La sesión cambió: las pilas vuelven a su raíz.
    let sessionChanged: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: container.session.generation) { await container.entry.load() }
            // Las entradas marcadas sin subir: cada cierto tiempo mientras la app está abierta (y al cambiar la sesión,
            // con la cuenta nueva: las de otra no se suben con esta).
            .task(id: container.session.generation) { await keepUploading() }
            // Cada entrada y cada salida: las listas guardadas de una sesión que terminó se borran; de las entradas
            // marcadas solo lo que ya tiene respuesta.
            .onChange(of: container.session.generation) {
                Task {
                    await container.rosters.sessionChanged()
                    await container.savedProfile.sessionChanged()
                    await container.scans.sessionChanged()
                    await container.scans.refreshCounts()
                    await container.charges.loadAll()
                    await container.others.refresh()
                }
                sessionChanged()
            }
            .onChange(of: scenePhase) { (_: ScenePhase, phase: ScenePhase) in
                switch phase {
                case .active:
                    // A lo mejor me dieron (o me quitaron) permisos desde el panel.
                    Task { await container.entry.load() }
                    Task { await container.notifications.refreshPermission() }
                    Task { await container.scans.uploadAll() }
                    Task { await container.others.refresh() }
                case .background:
                    // Si alguien atrasa el reloj mientras tanto, lo guardado no rejuvenece.
                    Task { await container.entry.noteTime() }
                    Task { await container.charges.noteTime() }
                    Task { await container.others.refresh() }
                default:
                    break
                }
            }
    }

    /// Sube lo pendiente de la cuenta con sesión cada dos minutos, mientras la app está abierta. Termina al cambiar la
    /// sesión (su tarea se cancela) y empieza otra con la nueva.
    private func keepUploading() async {
        while !Task.isCancelled {
            if container.connectivity.isOnline { await container.scans.uploadAll() }
            do {
                try await Task.sleep(for: .seconds(120))
            } catch {
                return
            }
        }
    }
}

/// Si hay red (`NetworkWatch`): el contenedor la sigue, y al volver se vuelven a pedir mis permisos y se suben las
/// entradas.
private struct NetworkFollow: ViewModifier {
    let container: AppContainer
    let isOnline: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { container.connectivity.isOnline = isOnline }
            .onChange(of: isOnline) { (_: Bool, online: Bool) in
                container.connectivity.isOnline = online
                // Volvió la red: a lo mejor entré con los permisos guardados, y hay entradas que subir.
                if online {
                    Task { await container.entry.load() }
                    Task { await container.scans.uploadAll() }
                }
            }
    }
}

/// La notificación que se toca (también la que abrió la app antes de que la raíz se dibujara: `NotificationInbox`) y
/// los enlaces del sitio que abren la app.
private struct StaffLinksListener: ViewModifier {
    let inbox: NotificationInbox
    let site: URL
    /// Una notificación de Servidores: mis permisos y mis solicitudes se vuelven a pedir.
    let arrived: (PushDestination) -> Void
    let open: (StaffLinks.Destination) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                inbox.listenArrivals { (push: PushDestination) in arrived(push) }
                inbox.listen { (push: PushDestination) in
                    arrived(push)
                    if let destination = StaffLinks.destination(for: push, site: site) {
                        open(destination)
                    }
                }
            }
            .onDisappear { inbox.stopListening() }
            .onOpenURL { (url: URL) in
                if let destination = StaffLinks.appLink(for: url, site: site) {
                    open(destination)
                }
            }
    }
}

/// La app quedó a la vista: lo que esperaba se abre.
private struct WhenReady: ViewModifier {
    let isReady: Bool
    let becameReady: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: isReady) { (_: Bool, ready: Bool) in
                if ready { becameReady() }
            }
    }
}

/// La confirmación de descartar lo de otra cuenta: dice cuántas entradas y cobros, de cuándo, y que no se suben.
private struct OthersDiscardDialog: ViewModifier {
    let others: OthersPendingViewModel
    @Binding var confirming: OthersPendingViewModel.Discardable?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                OthersPendingViewModel.confirmationTitle,
                isPresented: isPresented,
                titleVisibility: .visible,
                presenting: confirming
            ) { (discardable: OthersPendingViewModel.Discardable) in
                Button("Descartar", role: .destructive) {
                    Task { await others.discard(discardable) }
                }
            } message: { (discardable: OthersPendingViewModel.Discardable) in
                Text(OthersPendingViewModel.confirmation(discardable))
            }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { confirming != nil }, set: { (shown: Bool) in if !shown { confirming = nil } })
    }
}

#Preview {
    RootView()
        .environment(AppContainer.preview)
        .amistadTheme(.servidores, dark: true)
}
