import AmistadCore
import Foundation

/// Lo que pinta Inicio, ya decidido y con formato. Se arma con lo que llegó de la API y la hora de ahora.
public struct HomeContent: Equatable, Sendable {
    /// El aviso que se destaca arriba.
    public let announcement: AnnouncementHighlight?
    /// La reunión general: en vivo o la próxima.
    public let gathering: GatheringCard?
    /// Mi próximo evento, confirmado o apartado, con sesión.
    public let nextEvent: NextEventCard?
    public let messages: MessagesShelf?
    /// Los eventos que se anuncian: hasta cuatro.
    public let events: [EventCard]
    public let groups: GroupsShelf?
    /// «Conoce Amistad».
    public let shortcuts: [ShortcutTile]

    /// - Parameters:
    ///   - site: el sitio público, para leer los atajos (una ruta de la app se abre en la app).
    ///   - isSignedIn: un atajo a una página que pide sesión (un registro, mi familia) sin sesión va al sitio.
    public init(feed: HomeFeed, mine: HomeMine?, now: Date, site: URL, isSignedIn: Bool) {
        announcement = feed.featuredAnnouncement(now: now).map {
            AnnouncementHighlight(announcement: $0, unreadCount: feed.announcements.unreadCount ?? 0)
        }
        gathering = GatheringCard(live: feed.live, event: feed.gatheringEvent, now: now)
        nextEvent = mine?.nextRegistration.map { NextEventCard(registration: $0, now: now) }
        messages = feed.messages.nodes.isEmpty
            ? nil
            : MessagesShelf(messages: feed.messages.nodes, series: feed.seriesList.nodes.first, now: now)
        events = Array(feed.upcomingEvents.prefix(4))
        groups = feed.config.features.groups && !feed.groups.nodes.isEmpty
            ? GroupsShelf(groups: feed.groups.nodes, isComplete: !feed.groups.pageInfo.hasNextPage)
            : nil
        // Un atajo sin a dónde ir no se pinta; el de «Dar» tampoco con `giving` apagada. El color sigue el lugar del
        // atajo en el panel.
        let giving = feed.config.features.giving
        shortcuts = feed.config.home.shortcuts.enumerated().compactMap { index, shortcut in
            guard let url = LinkTarget.url(fromLink: shortcut.link, site: site),
                  giving || !SiteLink.isGiving(url, site: site) else { return nil }
            return ShortcutTile(index: index, label: shortcut.label.localized, target: LinkTarget(url: url, site: site, isSignedIn: isSignedIn))
        }
    }
}

extension HomeFeed {
    /// El evento de la próxima reunión general, para saber sus horarios y cómo llegar.
    var gatheringEvent: EventCard? {
        guard let next = live.nextGathering else { return nil }
        return events.nodes.first { $0.id == next.eventId }
    }

    /// El aviso que se destaca en Inicio: el más reciente si no lo he leído o si es de esta semana.
    func featuredAnnouncement(now: Date) -> Announcement? {
        guard let latest = announcements.nodes.first else { return nil }
        if latest.read == false {
            return latest
        }
        let week: TimeInterval = 7 * 24 * 60 * 60
        return now.timeIntervalSince(latest.sentAt) < week ? latest : nil
    }

    /// Los eventos que se anuncian en Inicio: publicados y que no son la reunión de cada semana.
    var upcomingEvents: [EventCard] {
        events.nodes.filter { $0.status == .published && !$0.isGeneralMeeting }
    }
}

// MARK: - Aviso

public struct AnnouncementHighlight: Equatable, Sendable {
    public let title: String
    /// «3 avisos» o «Aviso».
    public let tag: String

    init(announcement: Announcement, unreadCount: Int) {
        title = announcement.title.localized
        tag = unreadCount > 1 ? "\(unreadCount) avisos" : "Aviso"
    }
}

// MARK: - Próxima reunión

public struct GatheringCard: Equatable, Sendable {
    public let isLive: Bool
    /// «En vivo ahora» o «Próxima reunión».
    public let overline: String
    /// «Faltan 2 h 40 min», solo antes de que empiece.
    public let countdown: String?
    public let title: String
    /// Los horarios del día de la reunión; si no vienen, la hora en que empieza.
    public let subtitle: String?
    public let mapsURL: URL?
    /// Sin el video de la transmisión, «Ver en vivo» abre esta dirección fuera de la app.
    public let watchURL: URL?
    /// El video de la transmisión, si viene: «Ver en vivo» lo abre en el reproductor de la app.
    public let liveVideoId: String?

    /// `nil` si no hay transmisión ni reunión próxima.
    init?(live: Live, event: EventCard?, now: Date) {
        guard live.isLive || live.nextGathering != nil else { return nil }
        isLive = live.isLive
        overline = live.isLive ? "En vivo ahora" : "Próxima reunión"
        if !live.isLive, let next = live.nextGathering {
            countdown = Fmt.countdown(to: next.startsAt, now: now)
        } else {
            countdown = nil
        }
        if live.isLive {
            title = "Estamos en vivo"
        } else if let next = live.nextGathering {
            title = Fmt.weekday(next.startsAt)
        } else {
            title = "Reunión general"
        }
        if let next = live.nextGathering {
            let day = CalendarDay(next.startsAt)
            if let match = event?.days.first(where: { $0.date == day }), let times = Fmt.times(of: match) {
                subtitle = times
            } else {
                subtitle = Fmt.time(next.startsAt)
            }
        } else {
            subtitle = nil
        }
        mapsURL = webURL(event?.location?.mapsUrl)
        watchURL = webURL(live.watchUrl)
        liveVideoId = live.isLive ? live.youtubeVideoId.flatMap { $0.isEmpty ? nil : $0 } : nil
    }
}

// MARK: - Tu próximo evento

public struct NextEventCard: Equatable, Sendable {
    public let registration: MyRegistration
    /// «Dic», para el mosaico de fecha.
    public let month: String?
    public let day: String
    public let title: String
    /// «Vie · 6:00 p.m. · 2 boletos», o «Apartado · paga antes del viernes 18 de diciembre, 6:00 p.m.» (si ya
    /// pasó la fecha y la API todavía no lo marca vencido: «Apartado · venció el plazo de pago»).
    public let detail: String
    /// «Boleto» o «Boletos»; `nil` si todavía no tiene (un apartado no tiene).
    public let ticketsButton: String?
    /// Un apartado: tocar la tarjeta abre mi registro, donde dice cuánto falta y hasta cuándo.
    public let opensRegistration: Bool

    init(registration: MyRegistration, now: Date) {
        self.registration = registration
        let event = registration.event
        month = event.startsOn.date.map(Fmt.shortMonth)
        day = String(event.startsOn.day)
        title = event.title.localized

        if registration.status == .pendingPayment {
            detail = Self.detail(of: registration, at: now) ?? "Apartado"
            ticketsButton = nil
            opensRegistration = true
            return
        }
        var parts: [String] = []
        if let date = event.startsOn.date {
            parts.append(Fmt.shortWeekday(date))
        }
        if let start = registration.activeTickets.compactMap(\.sessionStartsAt).first {
            parts.append(Fmt.time(start))
        }
        let count = registration.activeTickets.count
        if count > 0 {
            parts.append(count == 1 ? "1 boleto" : "\(count) boletos")
        }
        detail = parts.joined(separator: " · ")
        ticketsButton = count == 0 ? nil : (count == 1 ? "Boleto" : "Boletos")
        opensRegistration = false
    }

    /// Lo que se dice a la hora `now`: el reloj de un apartado de tarjeta avanza mientras se ve.
    public func detail(at now: Date) -> String {
        opensRegistration ? Self.detail(of: registration, at: now) ?? detail : detail
    }

    /// «Termina tu pago · quedan 12 min», «Apartado · paga antes del …», o que venció.
    static func detail(of registration: MyRegistration, at now: Date) -> String? {
        guard let due = registration.paymentDue(at: now) else { return nil }
        switch due {
        case .cardHold(let until):
            return "Termina tu pago · \(Fmt.timeLeft(until: until, now: now) ?? "venció el apartado")"
        case .cardHoldExpired:
            return "Apartado · venció el plazo para pagar"
        case .payBy(let date):
            return "Apartado · paga antes del \(inSentence(Fmt.dayAndTime(date)))"
        case .payByPassed:
            return "Apartado · venció el plazo de pago"
        case .unpaid:
            return "Apartado · falta pagar"
        }
    }

    /// «Viernes 18 de diciembre» a media frase: «viernes 18 de diciembre».
    private static func inSentence(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }
}

// MARK: - Mensajes

public struct MessagesShelf: Equatable, Sendable {
    /// El más reciente, en grande.
    public let latest: MessageCard
    /// Los demás, en el estante.
    public let others: [MessageCard]
    /// La serie actual.
    public let series: SeriesRow?

    init(messages: [MessageSummary], series: SeriesSummary?, now: Date) {
        let cards = messages.map { MessageCard(message: $0, now: now) }
        latest = cards[0]
        others = Array(cards.dropFirst())
        self.series = series.flatMap(SeriesRow.init)
    }
}

public struct MessageCard: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let thumbnailURL: URL?
    /// «42 min»
    public let duration: String?
    /// «hace 2 días»
    public let published: String?
    /// Lleva la etiqueta «Nuevo» durante los primeros siete días.
    public let isNew: Bool
    /// Se ve en la app.
    public let message: MessageSummary

    init(message: MessageSummary, now: Date) {
        self.message = message
        id = message.id
        title = message.title
        thumbnailURL = webURL(message.thumbnailUrl)
        duration = message.durationSeconds.map(Fmt.duration(seconds:))
        published = message.publishedAt.map { Fmt.relative($0, now: now) }
        isNew = message.publishedAt.map { now.timeIntervalSince($0) < 7 * 24 * 60 * 60 } ?? false
    }
}

public struct SeriesRow: Equatable, Sendable {
    /// La serie: se ve en la app.
    public let id: String
    public let title: String
    /// «6 mensajes»
    public let subtitle: String

    init?(series: SeriesSummary) {
        id = series.id
        title = series.title
        subtitle = series.itemCount == 1 ? "1 mensaje" : "\(series.itemCount) mensajes"
    }
}

// MARK: - Grupos

public struct GroupsShelf: Equatable, Sendable {
    /// Un mosaico por tipo de grupo que tenga grupos, en el orden de `GroupType.shown`.
    public let tiles: [GroupTile]

    init(groups: [GroupSummary], isComplete: Bool) {
        tiles = GroupType.shown.compactMap { kind in
            let count = groups.filter { $0.type == kind }.count
            guard count > 0 else { return nil }
            // Si llegaron todos los grupos, el conteo es exacto y se muestra.
            return GroupTile(type: kind, title: kind.title, count: isComplete ? (count == 1 ? "1 grupo" : "\(count) grupos") : nil)
        }
    }
}

public struct GroupTile: Identifiable, Equatable, Sendable {
    public let type: GroupType
    public let title: String
    /// «3 grupos», solo si llegaron todos.
    public let count: String?

    public var id: GroupType { type }
}

// MARK: - Conoce Amistad

public struct ShortcutTile: Identifiable, Equatable, Sendable {
    /// Su lugar en el estante: decide el color.
    public let index: Int
    public let label: String
    /// A dónde lleva: una pantalla de la app o el navegador.
    public let target: LinkTarget

    public var id: Int { index }
}
