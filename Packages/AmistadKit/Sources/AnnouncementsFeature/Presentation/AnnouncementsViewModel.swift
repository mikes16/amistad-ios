import AmistadCore
import Foundation
import Observation

/// El buzón de avisos: lo que la iglesia mandó, del más nuevo al más viejo.
@MainActor
@Observable
public final class AnnouncementsViewModel {
    /// Lo leído es de cada cuenta: el buzón de otra sesión no se muestra, cuenta como cargando.
    public var state: ViewState<PagedItems<Announcement>> {
        loadedGeneration == session.generation ? loadedState : .loading
    }
    /// Cuántos avisos no he leído, según la primera página.
    public var unreadCount: Int {
        loadedGeneration == session.generation ? loadedUnreadCount : 0
    }
    /// El área elegida en los filtros; `nil` es «Todos».
    public var selectedCategory: String?

    private var loadedState: ViewState<PagedItems<Announcement>> = .loading
    private var loadedUnreadCount = 0
    /// De qué sesión es el buzón.
    private var loadedGeneration: Int?
    private let repository: any AnnouncementsRepository
    private let session: any SessionStatus
    private let now: @Sendable () -> Date
    private var isLoadingMore = false

    public init(
        repository: any AnnouncementsRepository,
        session: any SessionStatus,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.session = session
        self.now = now
    }

    /// Las áreas de los avisos que ya llegaron, en el orden en que aparecen.
    public var categories: [String] {
        var seen: [String] = []
        for announcement in state.value?.items ?? [] where !seen.contains(announcement.audience) {
            seen.append(announcement.audience)
        }
        return seen
    }

    /// Los filtros se muestran solo si hay más de un área.
    public var showsFilters: Bool { categories.count > 1 }

    /// Los avisos del área elegida, agrupados: hoy, esta semana y antes.
    public var sections: [AnnouncementSection] {
        let items = state.value?.items ?? []
        let visible = items.filter { selectedCategory == nil || $0.audience == selectedCategory }
        let now = now()
        let today = CalendarDay(now)
        let weekAgo = now.addingTimeInterval(-7 * 24 * 60 * 60)

        let fromToday = visible.filter { CalendarDay($0.sentAt) == today }
        let fromWeek = visible.filter { CalendarDay($0.sentAt) != today && $0.sentAt >= weekAgo }
        let older = visible.filter { $0.sentAt < weekAgo }

        var result: [AnnouncementSection] = []
        if !fromToday.isEmpty {
            let title = unreadCount > 0 ? "Hoy · \(unreadCount) sin leer" : "Hoy"
            result.append(AnnouncementSection(title: title, rows: fromToday.map { AnnouncementRow($0, now: now) }))
        }
        if !fromWeek.isEmpty {
            result.append(AnnouncementSection(title: "Esta semana", rows: fromWeek.map { AnnouncementRow($0, now: now) }))
        }
        if !older.isEmpty {
            result.append(AnnouncementSection(title: "Antes", rows: older.map { AnnouncementRow($0, now: now) }))
        }
        return result
    }

    /// Hay más avisos que pedir al llegar al final.
    public var hasMore: Bool { state.value?.hasMore ?? false }

    /// Cambia con cada entrada y cada salida: la pantalla vuelve a pedir el buzón.
    public var sessionGeneration: Int { session.generation }

    /// Pide la primera página. Abrir el buzón cuenta como leerlo.
    public func load() async {
        let generation = session.generation
        if loadedGeneration != generation {
            loadedState = .loading
            loadedUnreadCount = 0
            loadedGeneration = generation
        }
        loadedState.startLoading()
        let loaded: Bool
        do {
            let inbox = try await repository.inbox(after: nil)
            // Lo leído es de cada cuenta: un buzón pedido con otra sesión se descarta.
            guard session.generation == generation else { return }
            loadedUnreadCount = inbox.unreadCount ?? 0
            loadedState.replace(with: inbox.page)
            loaded = true
        } catch {
            // De otra sesión, o cancelada (no es un error ni cuenta como hecha): no cambia lo que se ve.
            guard session.generation == generation, !isCancellation(error) else { return }
            loadedState.fail(with: error)
            loaded = false
        }
        // La API guarda lo leído por persona, así que pide sesión (la misma con la que se pidió el buzón).
        if session.isSignedIn, session.generation == generation, loaded, state.value != nil {
            try? await repository.markRead(upTo: nil)
        }
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía; al volver a llegar al final lo intenta de nuevo.
    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        let generation = session.generation
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let inbox = try? await repository.inbox(after: cursor), session.generation == generation {
            loadedState.append(inbox.page, after: cursor)
        }
    }
}

/// Un grupo del buzón: «Hoy», «Esta semana» o «Antes».
public struct AnnouncementSection: Identifiable, Equatable, Sendable {
    public let title: String
    public let rows: [AnnouncementRow]

    public var id: String { title }
}

/// Un aviso en el buzón, con sus textos listos.
public struct AnnouncementRow: Identifiable, Equatable, Sendable {
    public let announcement: Announcement
    /// «Jóvenes · hace 2 horas».
    public let overline: String
    public let title: String
    public let body: String
    public let isUnread: Bool

    public var id: Announcement.ID { announcement.id }

    init(_ announcement: Announcement, now: Date) {
        self.announcement = announcement
        overline = "\(announcement.audience) · \(Fmt.relative(announcement.sentAt, now: now))"
        title = announcement.title.localized
        body = announcement.body.localized
        isUnread = announcement.read == false
    }
}

extension Announcement {
    /// A quién va: el nombre de su área, o toda la iglesia.
    var audience: String {
        categoryName?.localized ?? "Toda la iglesia"
    }
}
