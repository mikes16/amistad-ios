import Foundation

// MARK: - Respuestas de cada operación

/// Lo que Inicio muestra a cualquiera, con o sin sesión. Una sola llamada.
public struct HomeFeed: Decodable, Sendable {
    public let live: Live
    public let announcements: AnnouncementInbox
    public let messages: Page<MessageSummary>
    public let seriesList: Page<SeriesSummary>
    public let events: Page<EventCard>
    public let groups: Page<GroupSummary>
    public let config: RemoteConfig
}

/// Lo que Inicio agrega con sesión: el saludo y mis registros próximos.
public struct HomeMine: Decodable, Sendable {
    public let me: Me
    public let registrations: [MyRegistration]

    /// Mi próximo evento confirmado, con sus boletos.
    public var nextRegistration: MyRegistration? {
        registrations.first { $0.status == .confirmed && !$0.event.cancelled }
    }
}

struct MeData: Decodable, Sendable { let me: Me }
struct AnnouncementsData: Decodable, Sendable { let announcements: AnnouncementInbox }
struct AnnouncementData: Decodable, Sendable { let announcement: Announcement }
struct MarkAnnouncementsReadData: Decodable, Sendable { let markAnnouncementsRead: AnnouncementsReadState }
struct MarkAnnouncementOpenedData: Decodable, Sendable { let markAnnouncementOpened: Bool }
struct NotificationPreferencesData: Decodable, Sendable { let notificationPreferences: NotificationPreferences }
struct UpdateNotificationPreferencesData: Decodable, Sendable { let updateNotificationPreferences: NotificationPreferences }
struct RegisterDeviceData: Decodable, Sendable { let registerDevice: Device }
struct UnregisterDeviceData: Decodable, Sendable { let unregisterDevice: Bool }
struct EventsData: Decodable, Sendable { let events: Page<EventCard> }
struct MessagesData: Decodable, Sendable { let messages: Page<MessageSummary> }
struct GroupsData: Decodable, Sendable { let groups: Page<GroupSummary> }

// MARK: - Llamadas

public extension GraphQLClient {
    /// Inicio, parte pública. `from` es el día de hoy en la iglesia.
    func home(from day: CalendarDay = CalendarDay(Date())) async throws -> HomeFeed {
        try await perform(GraphQLOperation<HomeFeed>("Home"), variables: ["from": .string(day.iso)])
    }

    /// Inicio, parte con sesión.
    func homeMine() async throws -> HomeMine {
        try await perform(GraphQLOperation<HomeMine>("HomeMine"))
    }

    func me() async throws -> Me {
        try await perform(GraphQLOperation<MeData>("Me")).me
    }

    // MARK: Avisos

    /// El buzón de avisos. Sin sesión trae los avisos para todos, sin leídos.
    func announcements(first: Int = 20, after: String? = nil) async throws -> AnnouncementInbox {
        var variables: [String: JSONValue] = ["first": .int(first)]
        if let after { variables["after"] = .string(after) }
        return try await perform(GraphQLOperation<AnnouncementsData>("Announcements"), variables: variables).announcements
    }

    /// Un aviso por id: es a donde lleva una notificación de tipo `announcement`.
    func announcement(id: String) async throws -> Announcement {
        try await perform(GraphQLOperation<AnnouncementData>("Announcement"), variables: ["id": .string(id)]).announcement
    }

    /// Marca el buzón como leído hasta `id`, o hasta ahora si no se manda. Pide sesión.
    @discardableResult
    func markAnnouncementsRead(upTo id: String? = nil) async throws -> AnnouncementsReadState {
        var variables: [String: JSONValue] = [:]
        if let id { variables["upToId"] = .string(id) }
        return try await perform(
            GraphQLOperation<MarkAnnouncementsReadData>("MarkAnnouncementsRead"),
            variables: variables
        ).markAnnouncementsRead
    }

    /// Cuenta que la persona abrió el aviso (una vez por cuenta). Alimenta las estadísticas del panel.
    @discardableResult
    func markAnnouncementOpened(id: String) async throws -> Bool {
        try await perform(
            GraphQLOperation<MarkAnnouncementOpenedData>("MarkAnnouncementOpened"),
            variables: ["id": .string(id)]
        ).markAnnouncementOpened
    }

    // MARK: Notificaciones

    func notificationPreferences() async throws -> NotificationPreferences {
        try await perform(GraphQLOperation<NotificationPreferencesData>("NotificationPreferences")).notificationPreferences
    }

    /// Cambia mis avisos. Lo que no se manda no cambia.
    func updateNotificationPreferences(
        eventReminders: Bool? = nil,
        categories: [String: Bool] = [:]
    ) async throws -> NotificationPreferences {
        var input: [String: JSONValue] = [:]
        if let eventReminders { input["eventReminders"] = .bool(eventReminders) }
        if !categories.isEmpty {
            input["categories"] = .array(categories.sorted { $0.key < $1.key }.map { entry in
                .object(["categoryId": .string(entry.key), "enabled": .bool(entry.value)])
            })
        }
        return try await perform(
            GraphQLOperation<UpdateNotificationPreferencesData>("UpdateNotificationPreferences"),
            variables: ["input": .object(input)]
        ).updateNotificationPreferences
    }

    /// Registra este teléfono para recibir notificaciones. Pide sesión.
    /// - Parameters:
    ///   - installationId: id que la app genera una vez y no cambia.
    ///   - pushToken: token de Firebase Cloud Messaging (no el de APNs); `nil` si la persona no dio permiso.
    @discardableResult
    func registerDevice(installationId: String, pushToken: String?) async throws -> Device {
        let input: [String: JSONValue] = [
            "app": .string(configuration.app.rawValue),
            "platform": .string("ios"),
            "appVersion": .string(configuration.appVersion),
            "installationId": .string(installationId),
            "pushToken": pushToken.map(JSONValue.string) ?? .null,
        ]
        return try await perform(
            GraphQLOperation<RegisterDeviceData>("RegisterDevice"),
            variables: ["input": .object(input)]
        ).registerDevice
    }

    /// Da de baja este teléfono, al cerrar sesión.
    @discardableResult
    func unregisterDevice(installationId: String) async throws -> Bool {
        try await perform(
            GraphQLOperation<UnregisterDeviceData>("UnregisterDevice"),
            variables: ["installationId": .string(installationId)]
        ).unregisterDevice
    }

    // MARK: Listas

    func events(first: Int = 20, after: String? = nil, from day: CalendarDay? = CalendarDay(Date())) async throws -> Page<EventCard> {
        var variables: [String: JSONValue] = ["first": .int(first)]
        if let after { variables["after"] = .string(after) }
        if let day { variables["from"] = .string(day.iso) }
        return try await perform(GraphQLOperation<EventsData>("Events"), variables: variables).events
    }

    func messages(first: Int = 20, after: String? = nil, kind: MessageKind? = .message) async throws -> Page<MessageSummary> {
        var variables: [String: JSONValue] = ["first": .int(first)]
        if let after { variables["after"] = .string(after) }
        if let kind, kind != .unknown { variables["kind"] = .string(kind.rawValue) }
        return try await perform(GraphQLOperation<MessagesData>("Messages"), variables: variables).messages
    }

    func groups(first: Int = 50, after: String? = nil) async throws -> Page<GroupSummary> {
        var variables: [String: JSONValue] = ["first": .int(first)]
        if let after { variables["after"] = .string(after) }
        return try await perform(GraphQLOperation<GroupsData>("Groups"), variables: variables).groups
    }
}
