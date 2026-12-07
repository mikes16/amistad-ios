import AmistadAPI
import AmistadCore
import Foundation

// Respuestas de `Home.graphql` y `HomeMine.graphql`, con la forma exacta de cada operación.
// Son internas: fuera de esta carpeta solo se ven las entidades del dominio.

/// Respuesta de `Home`.
struct HomeDTO: Decodable, Sendable {
    let live: LiveDTO
    let announcements: AnnouncementInboxDTO
    let messages: PageDTO<MessageDTO>
    let seriesList: PageDTO<SeriesDTO>
    let events: PageDTO<EventDTO>
    let groups: PageDTO<GroupDTO>
    let config: ConfigDTO

    func toDomain() -> HomeFeed {
        HomeFeed(
            live: live.toDomain(),
            announcements: announcements.toDomain(),
            messages: messages.toDomain { $0.toDomain() },
            seriesList: seriesList.toDomain { $0.toDomain() },
            events: events.toDomain { $0.toDomain() },
            groups: groups.toDomain { $0.toDomain() },
            config: config.toDomain()
        )
    }
}

/// Respuesta de `HomeMine`.
struct HomeMineDTO: Decodable, Sendable {
    let me: MeDTO
    let registrations: [RegistrationDTO]

    func toDomain() -> HomeMine {
        HomeMine(me: me.toDomain(), registrations: registrations.map { $0.toDomain() })
    }
}

// MARK: - En vivo

struct LiveDTO: Decodable, Sendable {
    let isLive: Bool
    let watchUrl: String?
    let youtubeVideoId: String?
    let nextGathering: NextGatheringDTO?

    func toDomain() -> Live {
        Live(isLive: isLive, watchUrl: watchUrl, youtubeVideoId: youtubeVideoId, nextGathering: nextGathering?.toDomain())
    }
}

struct NextGatheringDTO: Decodable, Sendable {
    let eventId: String
    let startsAt: Date
    let title: LocalizedTextDTO

    func toDomain() -> NextGathering {
        NextGathering(eventId: eventId, startsAt: startsAt, title: title.toDomain())
    }
}

// MARK: - Avisos

struct AnnouncementInboxDTO: Decodable, Sendable {
    let unreadCount: Int?
    let nodes: [AnnouncementDTO]
    let pageInfo: PageInfoDTO

    func toDomain() -> AnnouncementInbox {
        AnnouncementInbox(nodes: nodes.map { $0.toDomain() }, pageInfo: pageInfo.toDomain(), unreadCount: unreadCount)
    }
}

struct AnnouncementDTO: Decodable, Sendable {
    let id: String
    let title: LocalizedTextDTO
    let body: LocalizedTextDTO
    let categoryId: String?
    let categoryName: LocalizedTextDTO?
    let eventId: String?
    let link: String
    let read: Bool?
    let sentAt: Date

    func toDomain() -> Announcement {
        Announcement(
            id: id,
            title: title.toDomain(),
            body: body.toDomain(),
            categoryId: categoryId,
            categoryName: categoryName?.toDomain(),
            eventId: eventId,
            link: link,
            read: read,
            sentAt: sentAt
        )
    }
}

// MARK: - Mensajes

struct MessageDTO: Decodable, Sendable {
    let id: String
    let title: String
    let kind: String
    let thumbnailUrl: String?
    let durationSeconds: Int?
    let publishedAt: Date?
    let url: String
    let youtubeVideoId: String

    func toDomain() -> MessageSummary {
        MessageSummary(
            id: id,
            title: title,
            kind: MessageKind(apiValue: kind),
            thumbnailUrl: thumbnailUrl,
            durationSeconds: durationSeconds,
            publishedAt: publishedAt,
            url: url,
            youtubeVideoId: youtubeVideoId
        )
    }
}

struct SeriesDTO: Decodable, Sendable {
    let id: String
    let title: String
    let coverUrl: String?
    let itemCount: Int
    let youtubePlaylistId: String

    func toDomain() -> SeriesSummary {
        SeriesSummary(id: id, title: title, coverUrl: coverUrl, itemCount: itemCount, youtubePlaylistId: youtubePlaylistId)
    }
}

// MARK: - Eventos

struct EventDTO: Decodable, Sendable {
    let id: String
    let title: LocalizedTextDTO
    let summary: LocalizedTextDTO?
    let imageUrl: String?
    let startsOn: DayDTO
    let endsOn: DayDTO
    let status: String
    let type: String
    let category: CategoryDTO
    let location: LocationDTO?
    let days: [EventDayDTO]

    struct CategoryDTO: Decodable, Sendable {
        let id: String
        let name: LocalizedTextDTO
    }

    struct LocationDTO: Decodable, Sendable {
        let name: LocalizedTextDTO
        let room: LocalizedTextDTO?
        let address: String?
        let mapsUrl: String?
    }

    struct EventDayDTO: Decodable, Sendable {
        let id: String
        let date: DayDTO
        let startTime: String?
        let secondStartTime: String?
        let endTime: String?
        let isGeneralMeeting: Bool
    }

    func toDomain() -> EventCard {
        EventCard(
            id: id,
            title: title.toDomain(),
            summary: summary?.toDomain(),
            imageUrl: imageUrl,
            startsOn: startsOn.value,
            endsOn: endsOn.value,
            status: EventStatus(apiValue: status),
            type: EventType(apiValue: type),
            category: CategoryRef(id: category.id, name: category.name.toDomain()),
            location: location.map {
                EventPlace(name: $0.name.toDomain(), room: $0.room?.toDomain(), address: $0.address, mapsUrl: $0.mapsUrl)
            },
            days: days.map {
                EventDay(
                    id: $0.id,
                    date: $0.date.value,
                    startTime: $0.startTime,
                    secondStartTime: $0.secondStartTime,
                    endTime: $0.endTime,
                    isGeneralMeeting: $0.isGeneralMeeting
                )
            }
        )
    }
}

// MARK: - Grupos

struct GroupDTO: Decodable, Sendable {
    let id: String
    let name: String
    let type: String
    let zone: String?
    let weekday: Int?
    let time: String?
    let place: String?
    let leaderName: String?

    func toDomain() -> GroupSummary {
        GroupSummary(
            id: id,
            name: name,
            type: GroupType(apiValue: type),
            zone: zone,
            weekday: weekday,
            time: time,
            place: place,
            leaderName: leaderName
        )
    }
}

// MARK: - Configuración

struct ConfigDTO: Decodable, Sendable {
    let version: Int
    let maintenance: MaintenanceDTO
    let update: UpdateDTO?
    let features: FeaturesDTO
    let home: HomeConfigDTO
    let texts: TextsDTO
    /// Llegan con la operación, pero la app todavía no usa ninguno (ver `RemoteConfig`).
    let settings: [SettingDTO]

    struct MaintenanceDTO: Decodable, Sendable {
        let active: Bool
        let message: LocalizedTextDTO?
    }

    struct UpdateDTO: Decodable, Sendable {
        let required: Bool
        let recommended: Bool
        let minVersion: String
        let recommendedVersion: String
        let latestVersion: String
        let remindAfterDays: Int
        let storeUrl: String?
        let message: LocalizedTextDTO?
    }

    struct FeaturesDTO: Decodable, Sendable {
        let familySharing: Bool
        let giving: Bool
        let groups: Bool
        let guestRegistration: Bool
        let registration: Bool
        let wallet: Bool
    }

    struct HomeConfigDTO: Decodable, Sendable {
        let sections: [String]
        let shortcuts: [ShortcutDTO]
    }

    struct ShortcutDTO: Decodable, Sendable {
        let icon: String
        let link: String
        let label: LocalizedTextDTO
    }

    struct TextsDTO: Decodable, Sendable {
        let privacyUrl: String?
        let termsUrl: String?
        let supportPhone: String?
    }

    struct SettingDTO: Decodable, Sendable {
        let key: String
        let value: JSONValue
    }

    func toDomain() -> RemoteConfig {
        RemoteConfig(
            version: version,
            maintenance: Maintenance(active: maintenance.active, message: maintenance.message?.toDomain()),
            update: update.map {
                AppUpdate(
                    required: $0.required,
                    recommended: $0.recommended,
                    minVersion: $0.minVersion,
                    recommendedVersion: $0.recommendedVersion,
                    latestVersion: $0.latestVersion,
                    remindAfterDays: $0.remindAfterDays,
                    storeUrl: $0.storeUrl,
                    message: $0.message?.toDomain()
                )
            },
            features: Features(
                familySharing: features.familySharing,
                giving: features.giving,
                groups: features.groups,
                guestRegistration: features.guestRegistration,
                registration: features.registration,
                wallet: features.wallet
            ),
            home: HomeConfig(
                sections: home.sections,
                shortcuts: home.shortcuts.map { HomeShortcut(icon: $0.icon, link: $0.link, label: $0.label.toDomain()) }
            ),
            texts: LegalTexts(privacyUrl: texts.privacyUrl, termsUrl: texts.termsUrl, supportPhone: texts.supportPhone)
        )
    }
}

// MARK: - Con sesión

struct MeDTO: Decodable, Sendable {
    let personId: String
    let name: String
    let email: String?
    let phone: String?
    let language: String
    let hasStaffAccess: Bool
    let hasPanelAccess: Bool

    func toDomain() -> Me {
        Me(
            personId: personId,
            name: name,
            email: email,
            phone: phone,
            // Inicio no pide la fecha de nacimiento; un idioma que la app no conoce cuenta como español.
            language: Language(rawValue: language) ?? .es,
            hasStaffAccess: hasStaffAccess,
            hasPanelAccess: hasPanelAccess
        )
    }
}

struct RegistrationDTO: Decodable, Sendable {
    let id: String
    let status: String
    let balanceDue: Int
    let payBy: Date?
    let holdExpiresAt: Date?
    let event: EventSummaryDTO
    let tickets: [TicketDTO]

    struct EventSummaryDTO: Decodable, Sendable {
        let id: String
        let startsOn: DayDTO
        let endsOn: DayDTO
        let cancelled: Bool
        let title: LocalizedTextDTO
    }

    struct TicketDTO: Decodable, Sendable {
        let id: String
        let kind: String
        let status: String
        let code: String
        let sessionStartsAt: Date?
    }

    func toDomain() -> MyRegistration {
        MyRegistration(
            id: id,
            status: RegistrationStatus(apiValue: status),
            balanceDue: balanceDue,
            event: RegisteredEvent(
                id: event.id,
                title: event.title.toDomain(),
                startsOn: event.startsOn.value,
                endsOn: event.endsOn.value,
                cancelled: event.cancelled
            ),
            tickets: tickets.map {
                TicketSummary(
                    id: $0.id,
                    kind: TicketKind(apiValue: $0.kind),
                    status: TicketStatus(apiValue: $0.status),
                    code: $0.code,
                    sessionStartsAt: $0.sessionStartsAt
                )
            },
            payBy: payBy,
            holdExpiresAt: holdExpiresAt
        )
    }
}
