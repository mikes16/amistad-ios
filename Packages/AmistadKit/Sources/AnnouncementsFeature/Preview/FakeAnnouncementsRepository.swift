import AmistadCore
import Foundation

/// El buzón sin red, para vistas previas y pruebas.
public actor FakeAnnouncementsRepository: AnnouncementsRepository {
    private let all: [Announcement]
    private let unreadCount: Int?
    private let pageSize: Int
    private var error: (any Error)?

    /// Lo que se pidió, en orden.
    public private(set) var requestedCursors: [String?] = []
    public private(set) var markedRead: [Announcement.ID?] = []
    public private(set) var markedOpened: [Announcement.ID] = []

    /// - Parameter failing: si es `true`, todo falla sin conexión.
    public init(
        announcements: [Announcement] = Announcement.samples,
        unreadCount: Int? = 1,
        pageSize: Int = 20,
        failing: Bool = false
    ) {
        all = announcements
        self.unreadCount = unreadCount
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: (any Error)?) {
        self.error = error
    }

    public func inbox(after cursor: String?) async throws -> AnnouncementInbox {
        requestedCursors.append(cursor)
        if let error { throw error }
        let page = Page(slicing: all, first: pageSize, after: cursor)
        return AnnouncementInbox(nodes: page.nodes, pageInfo: page.pageInfo, unreadCount: unreadCount)
    }

    public func announcement(id: Announcement.ID) async throws -> Announcement {
        if let error { throw error }
        guard let found = all.first(where: { $0.id == id }) else {
            throw AppError(.failed, code: "not_found")
        }
        return found
    }

    public func markRead(upTo id: Announcement.ID?) async throws {
        markedRead.append(id)
        if let error { throw error }
    }

    public func markOpened(id: Announcement.ID) async throws {
        markedOpened.append(id)
        if let error { throw error }
    }
}

/// Mis preferencias sin red. Guarda los cambios en memoria.
public actor FakeNotificationPreferencesRepository: NotificationPreferencesRepository {
    private var current: NotificationPreferences
    private let failsToLoad: Bool
    private let failsToSave: Bool
    private var loadFailure: (any Error)?

    public private(set) var updates: [(eventReminders: Bool?, categories: [String: Bool])] = []

    public init(
        preferences: NotificationPreferences = .sample,
        failsToLoad: Bool = false,
        failsToSave: Bool = false
    ) {
        current = preferences
        self.failsToLoad = failsToLoad
        self.failsToSave = failsToSave
    }

    /// Desde ahora pedirlas falla con esto (`nil`: como se armó).
    public func setLoadFailure(_ error: (any Error)?) {
        loadFailure = error
    }

    public func preferences() async throws -> NotificationPreferences {
        if let loadFailure { throw loadFailure }
        if failsToLoad { throw AppError(.offline) }
        return current
    }

    public func update(eventReminders: Bool?, categories: [String: Bool]) async throws -> NotificationPreferences {
        updates.append((eventReminders, categories))
        if failsToSave { throw AppError(.offline) }
        current = NotificationPreferences(
            eventReminders: eventReminders ?? current.eventReminders,
            categories: current.categories.map {
                CategoryNotificationPreference(
                    categoryId: $0.categoryId,
                    enabled: categories[$0.categoryId] ?? $0.enabled,
                    name: $0.name
                )
            }
        )
        return current
    }
}

/// El registro del teléfono sin red: solo anota.
public actor FakeDeviceRegistry: DeviceRegistry {
    public private(set) var registered: [(installationId: String, pushToken: String?)] = []
    public private(set) var unregistered: [String] = []

    public init() {}

    public func register(installationId: String, pushToken: String?) async throws {
        registered.append((installationId, pushToken))
    }

    public func unregister(installationId: String) async throws {
        unregistered.append(installationId)
    }
}

// MARK: - View models de ejemplo

public extension AnnouncementsViewModel {
    static func preview(_ scenario: PreviewScenario = .samples, signedIn: Bool = true) -> AnnouncementsViewModel {
        let repository = FakeAnnouncementsRepository(
            announcements: scenario == .empty ? [] : Announcement.samples,
            failing: scenario == .offline
        )
        return AnnouncementsViewModel(repository: repository, session: FixedSession(isSignedIn: signedIn), now: { Sample.now })
    }
}

public extension AnnouncementDetailViewModel {
    static func preview(
        id: Announcement.ID = Announcement.samples[0].id,
        announcement: Announcement? = nil,
        repository: any AnnouncementsRepository = FakeAnnouncementsRepository()
    ) -> AnnouncementDetailViewModel {
        AnnouncementDetailViewModel(
            id: announcement?.id ?? id,
            announcement: announcement,
            repository: repository,
            session: FixedSession(isSignedIn: true)
        )
    }
}

public extension NotificationSettingsViewModel {
    static func preview(
        repository: any NotificationPreferencesRepository = FakeNotificationPreferencesRepository(),
        signedIn: Bool = true,
        permission: NotificationPermission = .authorized
    ) -> NotificationSettingsViewModel {
        NotificationSettingsViewModel(
            repository: repository,
            session: FixedSession(isSignedIn: signedIn),
            permissions: FixedNotificationPermissions(permission)
        )
    }
}

// MARK: - Ejemplos

public extension NotificationPreferences {
    static let sample = NotificationPreferences(
        eventReminders: true,
        categories: [
            CategoryNotificationPreference(categoryId: "c_1", enabled: true, name: LocalizedText(es: "Niños")),
            CategoryNotificationPreference(categoryId: "c_2", enabled: false, name: LocalizedText(es: "Jóvenes")),
        ]
    )
}
