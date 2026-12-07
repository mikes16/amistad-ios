import Foundation

// MARK: - En vivo y reuniones

/// Estado de la transmisión en vivo y la próxima reunión general.
public struct Live: Decodable, Hashable, Sendable {
    public let isLive: Bool
    public let watchUrl: String?
    public let youtubeVideoId: String?
    public let nextGathering: NextGathering?
}

public struct NextGathering: Decodable, Hashable, Sendable {
    public let eventId: String
    public let startsAt: Date
    public let title: LocalizedText
}

// MARK: - Avisos

/// Un aviso enviado, como se ve en el buzón.
public struct Announcement: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let body: LocalizedText
    public let categoryId: String?
    public let categoryName: LocalizedText?
    public let eventId: String?
    /// Dirección web del aviso: la misma que trae la notificación.
    public let link: String
    /// `nil` sin sesión.
    public let read: Bool?
    public let sentAt: Date
}

/// El buzón: avisos del más nuevo al más viejo.
public struct AnnouncementInbox: Decodable, Sendable {
    public let nodes: [Announcement]
    public let pageInfo: PageInfo
    /// `nil` sin sesión.
    public let unreadCount: Int?
}

public struct AnnouncementsReadState: Decodable, Hashable, Sendable {
    public let lastReadAt: Date
    public let unreadCount: Int
}

// MARK: - Mensajes

public struct MessageSummary: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let kind: MessageKind
    public let thumbnailUrl: String?
    public let durationSeconds: Int?
    public let publishedAt: Date?
    public let url: String
    public let youtubeVideoId: String
}

public struct SeriesSummary: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let coverUrl: String?
    public let itemCount: Int
    public let youtubePlaylistId: String
}

// MARK: - Eventos

public struct CategoryRef: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: LocalizedText
}

public struct EventPlace: Decodable, Hashable, Sendable {
    public let name: LocalizedText
    public let room: LocalizedText?
    public let address: String?
    public let mapsUrl: String?
}

public struct EventDay: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let date: CalendarDay
    /// `HH:MM`, hora de la iglesia.
    public let startTime: String?
    public let secondStartTime: String?
    public let endTime: String?
    public let isGeneralMeeting: Bool
}

/// Un evento como se ve en una lista o un estante.
public struct EventCard: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let summary: LocalizedText?
    public let imageUrl: String?
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let status: EventStatus
    public let type: EventType
    public let category: CategoryRef
    public let location: EventPlace?
    public let days: [EventDay]

    /// Es una reunión general (la de cada semana), no un evento especial.
    public var isGeneralMeeting: Bool {
        !days.isEmpty && days.allSatisfy(\.isGeneralMeeting)
    }
}

// MARK: - Grupos

public struct GroupSummary: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let type: GroupType
    public let zone: String?
    /// Día ISO: 1 = lunes … 7 = domingo.
    public let weekday: Int?
    /// `HH:MM`.
    public let time: String?
    public let place: String?
    public let leaderName: String?
}

// MARK: - Mi cuenta

public struct Me: Decodable, Hashable, Sendable {
    public let personId: String
    /// Vacío hasta que la persona lo captura.
    public let name: String
    public let email: String?
    public let phone: String?
    public let language: String
    public let hasStaffAccess: Bool
    public let hasPanelAccess: Bool

    /// El nombre de pila, para saludar.
    public var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? ""
    }
}

public struct RegisteredEvent: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let cancelled: Bool
}

public struct TicketSummary: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: TicketKind
    public let status: TicketStatus
    /// Código firmado que la app dibuja como QR.
    public let code: String
    public let sessionStartsAt: Date?
}

public struct MyRegistration: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let status: RegistrationStatus
    /// Lo que falta por pagar, en centavos.
    public let balanceDue: Int
    public let event: RegisteredEvent
    public let tickets: [TicketSummary]

    public var activeTickets: [TicketSummary] {
        tickets.filter { $0.status == .active }
    }
}

// MARK: - Notificaciones

public struct CategoryNotificationPreference: Decodable, Identifiable, Hashable, Sendable {
    public let categoryId: String
    public let enabled: Bool
    public let name: LocalizedText

    public var id: String { categoryId }
}

/// Qué avisos recibo. Son de la persona, no de la familia.
public struct NotificationPreferences: Decodable, Hashable, Sendable {
    public let eventReminders: Bool
    public let categories: [CategoryNotificationPreference]
}

/// El teléfono registrado para recibir notificaciones.
public struct Device: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let installationId: String
    public let hasPushToken: Bool
}

// MARK: - Configuración remota

public struct Maintenance: Decodable, Hashable, Sendable {
    public let active: Bool
    public let message: LocalizedText?
}

public struct AppUpdate: Decodable, Hashable, Sendable {
    public let required: Bool
    public let recommended: Bool
    public let minVersion: String
    public let recommendedVersion: String
    public let latestVersion: String
    public let remindAfterDays: Int
    public let storeUrl: String?
    public let message: LocalizedText?
}

/// Funciones encendidas. Una función apagada desaparece de la app.
public struct Features: Decodable, Hashable, Sendable {
    public let familySharing: Bool
    public let giving: Bool
    public let groups: Bool
    public let guestRegistration: Bool
    public let registration: Bool
    public let wallet: Bool
}

public struct HomeShortcut: Decodable, Hashable, Sendable {
    public let icon: String
    public let link: String
    public let label: LocalizedText
}

public struct HomeConfig: Decodable, Hashable, Sendable {
    /// Secciones de Inicio, en el orden que fijó el panel.
    public let sections: [String]
    public let shortcuts: [HomeShortcut]
}

public struct LegalTexts: Decodable, Hashable, Sendable {
    public let privacyUrl: String?
    public let termsUrl: String?
    public let supportPhone: String?
}

public struct AppSetting: Decodable, Hashable, Sendable {
    public let key: String
    public let value: JSONValue
}

public struct RemoteConfig: Decodable, Hashable, Sendable {
    /// Huella de la configuración: cambia cuando cambia algo.
    public let version: Int
    public let maintenance: Maintenance
    /// `nil` si la llamada no trae app y plataforma válidas.
    public let update: AppUpdate?
    public let features: Features
    public let home: HomeConfig
    public let texts: LegalTexts
    public let settings: [AppSetting]

    public func setting(_ key: String) -> JSONValue? {
        settings.first { $0.key == key }?.value
    }
}
