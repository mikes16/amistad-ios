import AmistadAPI
import AmistadDesign
import SwiftUI

/// Inicio: lo que pasa esta semana en la iglesia y la entrada a cada área.
struct HomeView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @Environment(\.palette) private var palette
    @StateObject private var model = HomeModel()

    let selectTab: (AppTab) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s28) {
                HomeGreeting(name: model.mine?.me.firstName ?? "")
                    .padding(.horizontal, Space.s20)

                if let feed = model.feed {
                    sections(feed)
                } else if let message = model.errorMessage {
                    ContentUnavailableView {
                        Label("No se pudo cargar", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Reintentar") {
                            Task { await reload() }
                        }
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                }
            }
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .refreshable { await reload() }
        .task(id: session.isSignedIn) { await reload() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Text("Amistad SLW")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    selectTab(.more)
                } label: {
                    if let me = model.mine?.me, !me.name.isEmpty {
                        Avatar(name: me.name)
                    } else {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 24))
                            .foregroundStyle(palette.ink)
                    }
                }
                .accessibilityLabel("Mi cuenta")
            }
        }
        .navigationDestination(for: HomeRoute.self) { route in
            switch route {
            case .announcements:
                AnnouncementsView()
            case .myEvents:
                MyEventsView(registrations: model.mine?.registrations ?? [])
            case .tickets(let registration):
                TicketsView(registration: registration)
            case .event(let event):
                EventDetailView(event: event)
            }
        }
    }

    private func reload() async {
        await model.load(api: environment.api, signedIn: session.isSignedIn)
        if let config = model.feed?.config {
            environment.config = config
        }
    }

    @ViewBuilder
    private func sections(_ feed: HomeFeed) -> some View {
        if let announcement = feed.featuredAnnouncement {
            NavigationLink(value: HomeRoute.announcements) {
                AnnouncementHighlight(announcement: announcement, unreadCount: feed.announcements.unreadCount ?? 0)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.s20)
        }

        if feed.live.isLive || feed.live.nextGathering != nil {
            GatheringHero(live: feed.live, event: feed.gatheringEvent)
                .padding(.horizontal, Space.s20)
        }

        if let registration = model.mine?.nextRegistration {
            NextEventSection(registration: registration)
                .padding(.horizontal, Space.s20)
        }

        if !feed.messages.nodes.isEmpty {
            MessagesSection(
                messages: feed.messages.nodes,
                series: feed.seriesList.nodes.first,
                showAll: { selectTab(.messages) }
            )
        }

        if !feed.upcomingEvents.isEmpty {
            EventsSection(events: Array(feed.upcomingEvents.prefix(4)), showAll: { selectTab(.events) })
                .padding(.horizontal, Space.s20)
        }

        if feed.config.features.groups, !feed.groups.nodes.isEmpty {
            GroupsSection(
                groups: feed.groups.nodes,
                isComplete: !feed.groups.pageInfo.hasNextPage,
                showAll: { selectTab(.groups) }
            )
        }

        InviteCard()
            .padding(.horizontal, Space.s20)

        if !feed.config.home.shortcuts.isEmpty {
            DiscoverSection(shortcuts: feed.config.home.shortcuts)
        }
    }
}

// MARK: - Saludo

private struct HomeGreeting: View {
    @Environment(\.palette) private var palette
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            Text(Fmt.longDay(Date()))
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            Text(name.isEmpty ? "Hola" : "Hola, \(name)")
                .textStyle(.titleLg)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - Aviso

private struct AnnouncementHighlight: View {
    @Environment(\.palette) private var palette
    let announcement: Announcement
    let unreadCount: Int

    var body: some View {
        HStack(spacing: Space.s12) {
            StatusTag(unreadCount > 1 ? "\(unreadCount) avisos" : "Aviso", tone: .accent)
            Text(announcement.title.localized)
                .textStyle(.bodyStrong)
                .foregroundStyle(palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            RowChevron()
        }
        .amistadCard(padding: Space.s14, radius: Radius.lg)
        .contentShape(Rectangle())
    }
}

// MARK: - Próxima reunión

private struct GatheringHero: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    let live: Live
    let event: EventCard?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            HStack(spacing: Space.s8) {
                Text(live.isLive ? "En vivo ahora" : "Próxima reunión")
                    .overlineStyle()
                    .foregroundStyle(palette.onMediaLabel)
                Spacer(minLength: 0)
                if !live.isLive, let next = live.nextGathering, let countdown = Fmt.countdown(to: next.startsAt) {
                    Text(countdown)
                        .overlineStyle()
                        .foregroundStyle(palette.onMediaMuted)
                }
            }

            VStack(alignment: .leading, spacing: Space.s4) {
                Text(title)
                    .textStyle(.titleLg)
                    .foregroundStyle(palette.onMedia)
                if let subtitle {
                    Text(subtitle)
                        .textStyle(.body)
                        .foregroundStyle(palette.onMediaMuted)
                }
            }

            HStack(spacing: Space.s10) {
                if let maps = webURL(event?.location?.mapsUrl) {
                    Button("Cómo llegar") { openURL(maps) }
                        .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                }
                if let watch = webURL(live.watchUrl) {
                    Button("Ver en vivo") { openURL(watch) }
                        .buttonStyle(.amistad(live.isLive ? .accent : .tonal, height: .medium, fullWidth: true))
                }
            }
        }
        .padding(Space.s20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.media, in: RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous))
    }

    private var title: String {
        if live.isLive {
            return "Estamos en vivo"
        }
        if let next = live.nextGathering {
            return Fmt.weekday(next.startsAt)
        }
        return "Reunión general"
    }

    /// Los horarios del día de la reunión; si no vienen, la hora en que empieza.
    private var subtitle: String? {
        guard let next = live.nextGathering else { return nil }
        let day = CalendarDay(next.startsAt)
        if let match = event?.days.first(where: { $0.date == day }), let times = Fmt.times(of: match) {
            return times
        }
        return Fmt.time(next.startsAt)
    }
}

// MARK: - Tu próximo evento

private struct NextEventSection: View {
    @Environment(\.palette) private var palette
    let registration: MyRegistration

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            SectionHeader("Tu próximo evento") {
                NavigationLink(value: HomeRoute.myEvents) {
                    LinkLabel("Mis eventos")
                }
            }
            HStack(spacing: Space.s12) {
                if let date = registration.event.startsOn.date {
                    DateTile(month: Fmt.shortMonth(date), day: String(registration.event.startsOn.day))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(registration.event.title.localized)
                        .textStyle(.bodyStrong)
                        .foregroundStyle(palette.ink)
                    Text(detail)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                Spacer(minLength: 0)
                if !registration.activeTickets.isEmpty {
                    NavigationLink(value: HomeRoute.tickets(registration)) {
                        Text(registration.activeTickets.count == 1 ? "Boleto" : "Boletos")
                    }
                    .buttonStyle(.amistad(.tint, height: .small))
                }
            }
            .amistadCard()
        }
    }

    private var detail: String {
        var parts: [String] = []
        if let date = registration.event.startsOn.date {
            parts.append(Fmt.shortWeekday(date))
        }
        if let start = registration.activeTickets.compactMap(\.sessionStartsAt).first {
            parts.append(Fmt.time(start))
        }
        let count = registration.activeTickets.count
        if count > 0 {
            parts.append(count == 1 ? "1 boleto" : "\(count) boletos")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Mensajes

private struct MessagesSection: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    let messages: [MessageSummary]
    let series: SeriesSummary?
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s12) {
            SectionHeader("Mensajes") {
                Button(action: showAll) {
                    LinkLabel("Ver todos")
                }
            }
            .padding(.horizontal, Space.s20)

            if let latest = messages.first {
                Button {
                    open(latest)
                } label: {
                    VStack(alignment: .leading, spacing: Space.s10) {
                        MediaThumb(
                            imageURL: webURL(latest.thumbnailUrl),
                            topTag: isNew(latest) ? "Nuevo" : nil,
                            bottomTag: latest.durationSeconds.map(Fmt.duration(seconds:))
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(latest.title)
                                .textStyle(.titleSm)
                                .foregroundStyle(palette.ink)
                                .multilineTextAlignment(.leading)
                            if let published = latest.publishedAt {
                                Text(Fmt.relative(published))
                                    .textStyle(.caption)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Space.s20)
            }

            if messages.count > 1 {
                Shelf {
                    ForEach(messages.dropFirst()) { message in
                        Button {
                            open(message)
                        } label: {
                            VStack(alignment: .leading, spacing: Space.s8) {
                                MediaThumb(
                                    imageURL: webURL(message.thumbnailUrl),
                                    cornerRadius: Radius.md,
                                    playSize: 36,
                                    bottomTag: message.durationSeconds.map(Fmt.duration(seconds:))
                                )
                                Text(message.title)
                                    .textStyle(.label)
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                if let published = message.publishedAt {
                                    Text(Fmt.relative(published))
                                        .textStyle(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                            .frame(width: 208, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let series, let playlist = URL(string: "https://www.youtube.com/playlist?list=\(series.youtubePlaylistId)") {
                Button {
                    openURL(playlist)
                } label: {
                    ListRow(
                        title: series.title,
                        subtitle: series.itemCount == 1 ? "1 mensaje" : "\(series.itemCount) mensajes"
                    ) {
                        StatusTag("Serie actual", tone: .brand)
                    } trailing: {
                        RowChevron()
                    }
                    .amistadCard(padding: Space.s14, radius: Radius.lg)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, Space.s20)
            }
        }
    }

    private func open(_ message: MessageSummary) {
        if let url = webURL(message.url) {
            openURL(url)
        }
    }

    /// «Nuevo» durante los primeros siete días.
    private func isNew(_ message: MessageSummary) -> Bool {
        guard let published = message.publishedAt else { return false }
        return Date().timeIntervalSince(published) < 7 * 24 * 60 * 60
    }
}

// MARK: - Próximos eventos

private struct EventsSection: View {
    let events: [EventCard]
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            SectionHeader("Próximos eventos") {
                Button(action: showAll) {
                    LinkLabel("Ver todos")
                }
            }
            VStack(spacing: Space.s10) {
                ForEach(events) { event in
                    NavigationLink(value: HomeRoute.event(event)) {
                        EventRow(event: event)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Un evento en una lista: fecha, categoría, título y horario. La comparten Inicio y Eventos.
struct EventRow: View {
    @Environment(\.palette) private var palette
    let event: EventCard

    var body: some View {
        HStack(spacing: Space.s12) {
            if let date = event.startsOn.date {
                DateTile(month: Fmt.shortMonth(date), day: String(event.startsOn.day))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(event.category.name.localized)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(event.title.localized)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                Text(Fmt.dayLine(of: event))
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if event.status == .cancelled {
                StatusTag("Cancelado", tone: .warning)
            } else {
                RowChevron()
            }
        }
        .amistadCard()
        .contentShape(Rectangle())
    }
}

// MARK: - Grupos

private struct GroupsSection: View {
    @Environment(\.palette) private var palette
    let groups: [GroupSummary]
    /// Llegaron todos los grupos, así que el conteo es exacto.
    let isComplete: Bool
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s12) {
            SectionHeader("Grupos") {
                Button(action: showAll) {
                    LinkLabel("Ver todos")
                }
            }
            .padding(.horizontal, Space.s20)

            Shelf {
                ForEach(GroupType.shown, id: \.self) { kind in
                    let count = groups.filter { $0.type == kind }.count
                    if count > 0 {
                        Button(action: showAll) {
                            Tile(
                                kind.title,
                                overline: isComplete ? (count == 1 ? "1 grupo" : "\(count) grupos") : nil,
                                color: kind.color(in: palette)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

extension GroupType {
    /// Los tipos en el orden en que se muestran.
    static let shown: [GroupType] = [.smallGroup, .ministry, .class, .other]

    var title: String {
        switch self {
        case .smallGroup: return "Grupos pequeños"
        case .ministry: return "Ministerios"
        case .class: return "Clases"
        case .other, .unknown: return "Otros"
        }
    }

    // La API todavía no trae los tipos de grupo del diseño (Matrimonios, Mujeres, LIFE…) ni su color:
    // mientras tanto cada tipo que sí existe toma uno de los colores de grupo.
    func color(in palette: Palette) -> Color {
        switch self {
        case .smallGroup: return palette.groupMatrimonios
        case .ministry: return palette.groupLife
        case .class: return palette.groupHombres
        case .other, .unknown: return palette.groupMujeres
        }
    }
}

// MARK: - Invita

private struct InviteCard: View {
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: Space.s12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Invita a alguien")
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                Text("Para este domingo")
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer(minLength: 0)
            ShareLink(item: AppInfo.siteURL, message: Text("Te invito este domingo a Amistad.")) {
                Text("Invitar")
            }
            .buttonStyle(.amistad(.tint, height: .small))
        }
        .amistadCard()
    }
}

// MARK: - Conoce Amistad

private struct DiscoverSection: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    let shortcuts: [HomeShortcut]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s12) {
            SectionHeader("Conoce Amistad")
                .padding(.horizontal, Space.s20)

            Shelf {
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { index, shortcut in
                    Button {
                        if let url = webURL(shortcut.link) {
                            openURL(url)
                        }
                    } label: {
                        Tile(shortcut.label.localized, color: colors[index % colors.count], shape: .portrait)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var colors: [Color] {
        [palette.brand, palette.media, palette.groupLife, palette.groupHombres]
    }
}
