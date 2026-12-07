import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Events`.
struct EventsResponse: Decodable, Sendable {
    let events: PageDTO<EventDTO>
}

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
