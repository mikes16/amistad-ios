import AmistadDesign
import SwiftUI

enum AppTab: Hashable {
    case home, events, messages, groups, more
}

/// La barra inferior del sistema con las cinco áreas de la app.
struct RootView: View {
    @EnvironmentObject private var push: PushManager
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: AppTab = .home
    @State private var openedAnnouncement: OpenedAnnouncement?

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                HomeView(selectTab: { tab = $0 })
            }
            .tabItem { Label("Inicio", systemImage: "house") }
            .tag(AppTab.home)

            NavigationStack {
                EventsView()
            }
            .tabItem { Label("Eventos", systemImage: "calendar") }
            .tag(AppTab.events)

            NavigationStack {
                MessagesView()
            }
            .tabItem { Label("Mensajes", systemImage: "play.rectangle") }
            .tag(AppTab.messages)

            NavigationStack {
                GroupsView()
            }
            .tabItem { Label("Grupos", systemImage: "person.2") }
            .tag(AppTab.groups)

            NavigationStack {
                MoreView()
            }
            .tabItem { Label("Más", systemImage: "line.3.horizontal") }
            .tag(AppTab.more)
        }
        .onChange(of: push.opened) { _, destination in
            guard let destination else { return }
            open(destination)
            push.opened = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await push.refreshAuthorization() }
            }
        }
        .sheet(item: $openedAnnouncement) { opened in
            NavigationStack {
                AnnouncementDetailView(id: opened.id, announcement: nil)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Cerrar") { openedAnnouncement = nil }
                        }
                    }
            }
        }
    }

    /// A dónde lleva cada notificación. Lo que todavía no tiene pantalla abre su página en el sitio.
    private func open(_ destination: PushDestination) {
        switch destination.kind {
        case .announcement:
            openedAnnouncement = OpenedAnnouncement(id: destination.refId)
        case .eventReminder, .registrationUpdate, .eventChange, .family, .staff, .unknown:
            if let link = destination.link {
                openURL(link)
            }
        }
    }
}

private struct OpenedAnnouncement: Identifiable {
    let id: String
}
