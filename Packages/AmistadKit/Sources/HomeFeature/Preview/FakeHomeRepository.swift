import AmistadCore
import Foundation

/// Inicio sin red, para vistas previas y pruebas.
public actor FakeHomeRepository: HomeRepository {
    private let homeFeed: HomeFeed
    private let homeMine: HomeMine
    private var error: (any Error)?

    /// Cuántas veces se pidió cada parte.
    public private(set) var feedRequests: [CalendarDay] = []
    public private(set) var mineRequests = 0

    /// - Parameter failing: si es `true`, las dos llamadas fallan sin conexión.
    public init(feed: HomeFeed = .sample, mine: HomeMine = .sample, failing: Bool = false) {
        homeFeed = feed
        homeMine = mine
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora las dos llamadas fallan con esto (`nil`: ya no fallan).
    public func setFailure(_ error: (any Error)?) {
        self.error = error
    }

    public func feed(from day: CalendarDay) async throws -> HomeFeed {
        feedRequests.append(day)
        if let error { throw error }
        return homeFeed
    }

    public func mine() async throws -> HomeMine {
        mineRequests += 1
        if let error { throw error }
        return homeMine
    }
}

public extension HomeViewModel {
    /// Inicio armado con datos de ejemplo y la hora fija de los ejemplos.
    static func preview(_ scenario: PreviewScenario = .samples, signedIn: Bool = true) -> HomeViewModel {
        HomeViewModel(
            repository: FakeHomeRepository(feed: scenario == .empty ? .empty : .sample, failing: scenario == .offline),
            session: FixedSession(isSignedIn: signedIn),
            registrationChanges: RegistrationChangeCounter(),
            inviteURL: URL(string: "https://somosamistad.org")!,
            now: { Sample.now }
        )
    }
}

// MARK: - Ejemplos

public extension HomeFeed {
    static let sample = HomeFeed(
        live: .sample,
        announcements: .sample,
        messages: Page(nodes: MessageSummary.samples, pageInfo: .last),
        seriesList: Page(nodes: [.sample], pageInfo: .last),
        events: Page(nodes: EventCard.samples, pageInfo: .last),
        groups: Page(nodes: GroupSummary.samples, pageInfo: .last),
        config: .sample
    )

    /// Una semana sin nada que mostrar.
    static let empty = HomeFeed(
        live: Live(isLive: false, watchUrl: nil, youtubeVideoId: nil, nextGathering: nil),
        announcements: AnnouncementInbox(nodes: [], pageInfo: .last, unreadCount: 0),
        messages: Page(nodes: [], pageInfo: .last),
        seriesList: Page(nodes: [], pageInfo: .last),
        events: Page(nodes: [], pageInfo: .last),
        groups: Page(nodes: [], pageInfo: .last),
        config: .sample
    )
}

public extension HomeMine {
    static let sample = HomeMine(me: .sample, registrations: MyRegistration.samples)
}

public extension Live {
    /// La reunión de mañana domingo, con transmisión.
    static let sample = Live(
        isLive: false,
        watchUrl: "https://www.youtube.com/@somosamistad/live",
        youtubeVideoId: nil,
        nextGathering: NextGathering(
            eventId: "ev_1",
            startsAt: Sample.date("2026-12-13T17:00:00Z"),
            title: LocalizedText(es: "Reunión general", en: "Sunday gathering")
        )
    )
}

public extension SeriesSummary {
    static let sample = SeriesSummary(
        id: "se_1",
        title: "Amistad con Dios",
        coverUrl: nil,
        itemCount: 6
    )
}

/// Las funciones recordadas, en memoria: para vistas previas y pruebas.
public final class MemoryFeaturesMemory: FeaturesMemory, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Features?
    /// Cuántas veces se recordó.
    public private(set) var remembers = 0

    public init(_ features: Features? = nil) {
        stored = features
    }

    public func remembered() -> Features? {
        lock.withLock { stored }
    }

    public func remember(_ features: Features) {
        lock.withLock {
            stored = features
            remembers += 1
        }
    }
}
