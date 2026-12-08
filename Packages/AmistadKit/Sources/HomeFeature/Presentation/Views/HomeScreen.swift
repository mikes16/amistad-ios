import AmistadCore
import AmistadDesign
import SwiftUI

/// Inicio: lo que pasa esta semana en la iglesia y la entrada a cada área.
public struct HomeScreen<ContinueWatching: View>: View {
    @Environment(\.palette) private var palette
    @State private var model: HomeViewModel
    private let navigate: (HomeDestination) -> Void
    private let continueWatching: ContinueWatching

    /// - Parameter continueWatching: «Seguir viendo», que arma la app (es de Mensajes).
    public init(model: HomeViewModel, navigate: @escaping (HomeDestination) -> Void, @ViewBuilder continueWatching: () -> ContinueWatching) {
        self.continueWatching = continueWatching()
        _model = State(initialValue: model)
        self.navigate = navigate
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s28) {
                HomeGreeting(today: model.today, greeting: model.greeting)
                    .padding(.horizontal, Space.s20)

                if let content = model.content {
                    sections(content)
                } else if let error = model.state.error {
                    ContentUnavailableView {
                        Label(error.title, systemImage: error.symbol)
                    } description: {
                        Text(error.message)
                    } actions: {
                        Button("Reintentar") {
                            Task { await model.load() }
                        }
                        // Sin señal en la puerta: el QR guardado, a un toque.
                        if model.offersSavedTickets {
                            Button("Ver mis boletos guardados") { navigate(.myTickets) }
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
        .refreshable { await model.load() }
        // Con cada entrada y cada salida (lo de una sesión no se queda esperando en otra) y cada vez que me
        // registro o cancelo («Tu próximo evento» cambia sin reiniciar).
        .task(id: model.reloadKey) { await model.load() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Text("Amistad SLW")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    navigate(.account)
                } label: {
                    if let name = model.accountName {
                        Avatar(name: name)
                    } else {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 24))
                            .foregroundStyle(palette.ink)
                    }
                }
                .accessibilityLabel("Mi cuenta")
            }
        }
    }

    @ViewBuilder
    private func sections(_ content: HomeContent) -> some View {
        if let announcement = content.announcement {
            Button {
                navigate(.announcements)
            } label: {
                AnnouncementHighlightCard(highlight: announcement)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.s20)
        }

        if let gathering = content.gathering {
            GatheringHero(card: gathering, navigate: navigate)
                .padding(.horizontal, Space.s20)
        }

        continueWatching
            .padding(.horizontal, Space.s20)

        if let next = content.nextEvent {
            NextEventSection(card: next, navigate: navigate)
                .padding(.horizontal, Space.s20)
        }

        if let messages = content.messages {
            MessagesSection(shelf: messages, showAll: { navigate(.allMessages) }, navigate: navigate)
        }

        if !content.events.isEmpty {
            EventsSection(events: content.events, navigate: navigate)
                .padding(.horizontal, Space.s20)
        }

        if let groups = content.groups {
            GroupsSection(shelf: groups, showAll: { navigate(.allGroups) })
        }

        InviteCard(url: model.inviteURL)
            .padding(.horizontal, Space.s20)

        if !content.shortcuts.isEmpty {
            DiscoverSection(shortcuts: content.shortcuts, navigate: navigate)
        }
    }
}

// MARK: - Saludo

private struct HomeGreeting: View {
    @Environment(\.palette) private var palette
    let today: String
    let greeting: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            Text(today)
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            Text(greeting)
                .textStyle(.titleLg)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - Aviso

private struct AnnouncementHighlightCard: View {
    @Environment(\.palette) private var palette
    let highlight: AnnouncementHighlight

    var body: some View {
        HStack(spacing: Space.s12) {
            StatusTag(highlight.tag, tone: .accent)
            Text(highlight.title)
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
    let card: GatheringCard
    let navigate: (HomeDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            HStack(spacing: Space.s8) {
                Text(card.overline)
                    .overlineStyle()
                    .foregroundStyle(palette.onMediaLabel)
                Spacer(minLength: 0)
                if let countdown = card.countdown {
                    Text(countdown)
                        .overlineStyle()
                        .foregroundStyle(palette.onMediaMuted)
                }
            }

            VStack(alignment: .leading, spacing: Space.s4) {
                Text(card.title)
                    .textStyle(.titleLg)
                    .foregroundStyle(palette.onMedia)
                if let subtitle = card.subtitle {
                    Text(subtitle)
                        .textStyle(.body)
                        .foregroundStyle(palette.onMediaMuted)
                }
            }

            HStack(spacing: Space.s10) {
                if let maps = card.mapsURL {
                    Button("Cómo llegar") { openURL(maps) }
                        .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                }
                // Con el video de la transmisión, en el reproductor de la app; sin él, la dirección fuera de la app.
                if let videoId = card.liveVideoId {
                    Button("Ver en vivo") { navigate(.live(videoId: videoId, title: card.title)) }
                        .buttonStyle(.amistad(.accent, height: .medium, fullWidth: true))
                } else if let watch = card.watchURL {
                    Button("Ver en vivo") { openURL(watch) }
                        .buttonStyle(.amistad(card.isLive ? .accent : .tonal, height: .medium, fullWidth: true))
                }
            }
        }
        .padding(Space.s20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.media, in: RoundedRectangle(cornerRadius: Radius.xxl, style: .continuous))
    }
}

// MARK: - Tu próximo evento

private struct NextEventSection: View {
    @Environment(\.palette) private var palette
    let card: NextEventCard
    let navigate: (HomeDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            SectionHeader("Tu próximo evento") {
                Button {
                    navigate(.myEvents)
                } label: {
                    LinkLabel("Mis eventos")
                }
            }
            if card.opensRegistration {
                // Un apartado: toda la tarjeta lleva a mi registro.
                Button {
                    navigate(.registration(card.registration))
                } label: {
                    row
                }
                .buttonStyle(.plain)
            } else {
                row
            }
        }
    }

    private var row: some View {
        HStack(spacing: Space.s12) {
            if let month = card.month {
                DateTile(month: month, day: card.day)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                // El reloj de un apartado de tarjeta avanza mientras se ve.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(card.detail(at: context.date))
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            if let tickets = card.ticketsButton {
                Button(tickets) {
                    navigate(.tickets(card.registration))
                }
                .buttonStyle(.amistad(.tint, height: .small))
            } else if card.opensRegistration {
                RowChevron()
            }
        }
        .amistadCard()
        .contentShape(Rectangle())
    }
}

// MARK: - Mensajes

private struct MessagesSection: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    let shelf: MessagesShelf
    let showAll: () -> Void
    let navigate: (HomeDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s12) {
            SectionHeader("Mensajes") {
                Button(action: showAll) {
                    LinkLabel("Ver todos")
                }
            }
            .padding(.horizontal, Space.s20)

            Button {
                open(shelf.latest)
            } label: {
                VStack(alignment: .leading, spacing: Space.s10) {
                    MediaThumb(
                        imageURL: shelf.latest.thumbnailURL,
                        topTag: shelf.latest.isNew ? "Nuevo" : nil,
                        bottomTag: shelf.latest.duration
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shelf.latest.title)
                            .textStyle(.titleSm)
                            .foregroundStyle(palette.ink)
                            .multilineTextAlignment(.leading)
                        if let published = shelf.latest.published {
                            Text(published)
                                .textStyle(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.s20)

            if !shelf.others.isEmpty {
                Shelf {
                    ForEach(shelf.others) { message in
                        Button {
                            open(message)
                        } label: {
                            VStack(alignment: .leading, spacing: Space.s8) {
                                MediaThumb(
                                    imageURL: message.thumbnailURL,
                                    cornerRadius: Radius.md,
                                    playSize: 36,
                                    bottomTag: message.duration
                                )
                                Text(message.title)
                                    .textStyle(.label)
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                if let published = message.published {
                                    Text(published)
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

            if let series = shelf.series {
                Button {
                    navigate(.series(id: series.id))
                } label: {
                    ListRow(title: series.title, subtitle: series.subtitle) {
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

    private func open(_ message: MessageCard) {
        navigate(.message(message.message))
    }
}

// MARK: - Próximos eventos

private struct EventsSection: View {
    let events: [EventCard]
    let navigate: (HomeDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            SectionHeader("Próximos eventos") {
                Button {
                    navigate(.allEvents)
                } label: {
                    LinkLabel("Ver todos")
                }
            }
            VStack(spacing: Space.s10) {
                ForEach(events) { event in
                    Button {
                        navigate(.event(event))
                    } label: {
                        EventRow(
                            month: event.monthLabel,
                            day: String(event.startsOn.day),
                            overline: event.category.name.localized,
                            title: event.title.localized,
                            detail: event.dayLine,
                            warning: event.status == .cancelled ? "Cancelado" : nil
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Grupos

private struct GroupsSection: View {
    @Environment(\.palette) private var palette
    let shelf: GroupsShelf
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
                ForEach(shelf.tiles) { tile in
                    Button(action: showAll) {
                        Tile(tile.title, overline: tile.count, color: tile.type.color(in: palette))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

extension GroupType {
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
    let url: URL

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
            ShareLink(item: url, message: Text("Te invito este domingo a Amistad.")) {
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
    let shortcuts: [ShortcutTile]
    let navigate: (HomeDestination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s12) {
            SectionHeader("Conoce Amistad")
                .padding(.horizontal, Space.s20)

            Shelf {
                ForEach(shortcuts) { shortcut in
                    Button {
                        navigate(.link(shortcut.target))
                    } label: {
                        Tile(shortcut.label, color: colors[shortcut.index % colors.count], shape: .portrait)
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

// MARK: - Vistas previas

#Preview("Con sesión") {
    NavigationStack {
        HomeScreen(model: .preview(signedIn: true), navigate: { _ in })
    }
}

#Preview("Sin sesión") {
    NavigationStack {
        HomeScreen(model: .preview(signedIn: false), navigate: { _ in })
    }
}

#Preview("Con error") {
    NavigationStack {
        HomeScreen(model: .preview(.offline), navigate: { _ in })
    }
}

public extension HomeScreen where ContinueWatching == EmptyView {
    /// Sin «Seguir viendo» (vistas previas).
    init(model: HomeViewModel, navigate: @escaping (HomeDestination) -> Void) {
        self.init(model: model, navigate: navigate) { EmptyView() }
    }
}
