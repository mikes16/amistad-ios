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
    @Environment(\.scenePhase) private var scenePhase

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

    var body: some View {
        Group {
            if container.entry.stage == .ready {
                tabs
            } else {
                NavigationStack {
                    StaffEntryScreen(model: container.entry) {
                        StaffSignInSlot(model: container.makeSignIn())
                    } account: {
                        AccountScreen(model: container.makeAccount())
                    }
                }
            }
        }
        .task(id: container.session.generation) { await container.entry.load() }
        // Las entradas marcadas sin subir: cada cierto tiempo mientras la app está abierta (y al cambiar la sesión, con
        // la cuenta nueva: las de otra no se suben con esta).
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
            todayPath = []
            eventsPath = []
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // A lo mejor me dieron (o me quitaron) permisos desde el panel.
                Task { await container.entry.load() }
                Task { await container.notifications.refreshPermission() }
                Task { await container.scans.uploadAll() }
                Task { await container.others.refresh() }
            } else if phase == .background {
                // Si alguien atrasa el reloj mientras tanto, lo guardado no rejuvenece.
                Task { await container.entry.noteTime() }
                Task { await container.charges.noteTime() }
                Task { await container.others.refresh() }
            }
        }
        .onAppear { container.connectivity.isOnline = network.isOnline }
        .onChange(of: network.isOnline) { _, online in
            container.connectivity.isOnline = online
            // Volvió la red: a lo mejor entré con los permisos guardados, y hay entradas que subir.
            if online {
                Task { await container.entry.load() }
                Task { await container.scans.uploadAll() }
            }
        }
        // La notificación que se toca, también la que abrió la app antes de que esta vista se dibujara.
        .onAppear {
            container.notifications.inbox.listen { push in
                if let destination = StaffLinks.destination(for: push, site: container.siteURL) {
                    open(destination)
                }
            }
        }
        .onDisappear { container.notifications.inbox.stopListening() }
        .onOpenURL { url in
            if let destination = StaffLinks.appLink(for: url, site: container.siteURL) {
                open(destination)
            }
        }
        .onChange(of: isReady) { _, ready in
            guard ready, let destination = waiting else { return }
            waiting = nil
            show(destination)
        }
        .accountGate(container.profile)
        // Mantenimiento y versión: no tapan el escáner (con su turno) ni la cola de entradas; entonces se avisa arriba.
        .serviceGate(container.gate, keepsWorking: isScanning || container.hasUnsentScans)
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            StaffStack(path: $todayPath) {
                TodayScreen(model: container.makeToday(), open: { todayPath.append(.event(id: $0)) })
            }
            .tabItem { Label("Hoy", systemImage: "sun.max") }
            .tag(StaffTab.today)

            StaffStack(path: $eventsPath) {
                StaffEventsScreen(model: container.makeEvents(), open: { eventsPath.append(.event(id: $0)) })
            }
            .tabItem { Label("Eventos", systemImage: "calendar") }
            .tag(StaffTab.events)

            NavigationStack {
                // Un cobro sin confirmar lleva a su evento, en «Hoy».
                AccountScreen(model: container.makeAccount()) { eventId in
                    tab = .today
                    todayPath.append(.event(id: eventId))
                }
            }
            .tabItem { Label("Yo", systemImage: "person.crop.circle") }
            .tag(StaffTab.me)
        }
        .confirmationDialog(
            OthersPendingViewModel.confirmationTitle,
            isPresented: discardDialog,
            titleVisibility: .visible,
            presenting: confirmingDiscard
        ) { discardable in
            Button("Descartar", role: .destructive) {
                Task { await container.others.discard(discardable) }
            }
        } message: { discardable in
            Text(OthersPendingViewModel.confirmation(discardable))
        }
        .safeAreaInset(edge: .top, spacing: 0) {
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
    }

    /// La confirmación de descartar lo de otra cuenta.
    private var discardDialog: Binding<Bool> {
        Binding(get: { confirmingDiscard != nil }, set: { if !$0 { confirmingDiscard = nil } })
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

    /// El escáner (o su historial) está abierto en alguna pestaña.
    private var isScanning: Bool {
        (todayPath + eventsPath).contains { route in
            switch route {
            case .scan, .scanHistory: true
            default: false
            }
        }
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

#Preview {
    RootView()
        .environment(AppContainer.preview)
        .amistadTheme(.servidores, dark: true)
}
