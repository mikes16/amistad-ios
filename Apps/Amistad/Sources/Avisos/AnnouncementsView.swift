import AmistadAPI
import AmistadDesign
import SwiftUI

/// El buzón de avisos: lo que la iglesia mandó, del más nuevo al más viejo.
struct AnnouncementsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @Environment(\.palette) private var palette
    @StateObject private var list = PagedList<Announcement>()
    @State private var unreadCount = 0
    @State private var category: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s14) {
                if list.items.isEmpty {
                    ListStatus(
                        isLoading: list.isLoading,
                        errorMessage: list.errorMessage,
                        emptyTitle: "Todavía no hay avisos",
                        emptySymbol: "bell",
                        retry: { Task { await reload() } }
                    )
                } else {
                    if categories.count > 1 {
                        filters
                    }
                    ForEach(groups, id: \.title) { group in
                        Text(group.title)
                            .overlineStyle()
                            .foregroundStyle(palette.inkMuted)
                            .padding(.horizontal, Space.s20)
                            .padding(.top, Space.s8)
                        VStack(spacing: Space.s10) {
                            ForEach(group.items) { announcement in
                                NavigationLink {
                                    AnnouncementDetailView(id: announcement.id, announcement: announcement)
                                } label: {
                                    AnnouncementRow(announcement: announcement)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Space.s20)
                    }
                    if list.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await list.loadMore { try await environment.api.announcements(after: $0).asPage } }
                    }
                }
            }
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Avisos")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    NotificationSettingsView()
                } label: {
                    Image(systemName: "bell.badge")
                }
                .accessibilityLabel("Notificaciones")
            }
        }
        .refreshable { await reload() }
        .task { await reload() }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s8) {
                Button {
                    category = nil
                } label: {
                    FilterChip("Todos", isSelected: category == nil)
                }
                ForEach(categories, id: \.self) { name in
                    Button {
                        category = name
                    } label: {
                        FilterChip(name, isSelected: category == name)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.s20)
        }
        .scrollIndicators(.hidden)
    }

    /// Las categorías de los avisos que ya llegaron, en el orden en que aparecen.
    private var categories: [String] {
        var seen: [String] = []
        for announcement in list.items where !seen.contains(announcement.audience) {
            seen.append(announcement.audience)
        }
        return seen
    }

    private var groups: [AnnouncementGroup] {
        let visible = list.items.filter { category == nil || $0.audience == category }
        let today = CalendarDay(Date())
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)

        let fromToday = visible.filter { CalendarDay($0.sentAt) == today }
        let fromWeek = visible.filter { CalendarDay($0.sentAt) != today && $0.sentAt >= weekAgo }
        let older = visible.filter { $0.sentAt < weekAgo }

        var result: [AnnouncementGroup] = []
        if !fromToday.isEmpty {
            let title = unreadCount > 0 ? "Hoy · \(unreadCount) sin leer" : "Hoy"
            result.append(AnnouncementGroup(title: title, items: fromToday))
        }
        if !fromWeek.isEmpty {
            result.append(AnnouncementGroup(title: "Esta semana", items: fromWeek))
        }
        if !older.isEmpty {
            result.append(AnnouncementGroup(title: "Antes", items: older))
        }
        return result
    }

    private func reload() async {
        await list.reload {
            let inbox = try await environment.api.announcements(after: $0)
            unreadCount = inbox.unreadCount ?? 0
            return inbox.asPage
        }
        // Abrir el buzón cuenta como leerlo. La API lo guarda por persona, así que pide sesión.
        if session.isSignedIn, list.errorMessage == nil, !list.items.isEmpty {
            _ = try? await environment.api.markAnnouncementsRead()
        }
    }
}

private struct AnnouncementGroup {
    let title: String
    let items: [Announcement]
}

extension AnnouncementInbox {
    var asPage: Page<Announcement> {
        Page(nodes: nodes, pageInfo: pageInfo)
    }
}

extension Announcement {
    /// A quién va: el nombre de su categoría, o toda la iglesia.
    var audience: String {
        categoryName?.localized ?? "Toda la iglesia"
    }
}

private struct AnnouncementRow: View {
    @Environment(\.palette) private var palette
    let announcement: Announcement

    var body: some View {
        HStack(alignment: .top, spacing: Space.s12) {
            VStack(alignment: .leading, spacing: Space.s4) {
                Text("\(announcement.audience) · \(Fmt.relative(announcement.sentAt))")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(announcement.title.localized)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                Text(announcement.body.localized)
                    .textStyle(.callout)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if announcement.read == false {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, Space.s6)
                    .accessibilityLabel("Sin leer")
            }
        }
        .amistadCard()
        .contentShape(Rectangle())
    }
}

/// Un aviso completo. Es a donde lleva la notificación: si llega solo el id, lo pide a la API.
struct AnnouncementDetailView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @Environment(\.palette) private var palette

    let id: String
    @State private var announcement: Announcement?
    @State private var errorMessage: String?

    init(id: String, announcement: Announcement?) {
        self.id = id
        _announcement = State(initialValue: announcement)
    }

    var body: some View {
        ScrollView {
            if let announcement {
                VStack(alignment: .leading, spacing: Space.s14) {
                    Text(announcement.audience)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    Text(announcement.title.localized)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                    Text("\(Fmt.longDay(announcement.sentAt)) · \(Fmt.time(announcement.sentAt))")
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                    Text(announcement.body.localized)
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s20)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("No se pudo cargar", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Reintentar") {
                        Task { await load() }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 48)
            }
        }
        .background(palette.bg)
        .navigationTitle("Aviso")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        if announcement == nil {
            do {
                announcement = try await environment.api.announcement(id: id)
                errorMessage = nil
            } catch {
                errorMessage = error.userMessage
            }
        }
        // «Abierto» se cuenta una vez por cuenta y alimenta las estadísticas del panel.
        if announcement != nil, session.isSignedIn {
            _ = try? await environment.api.markAnnouncementOpened(id: id)
        }
    }
}
