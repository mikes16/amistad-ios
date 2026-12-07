import AmistadAPI
import AmistadCore
import Foundation

/// Los eventos contra la API de GraphQL.
struct GraphQLEventsRepository: EventsRepository {
    let api: GraphQLClient
    /// Eventos por página.
    var pageSize = 20

    func events(after cursor: String?, from day: CalendarDay) async throws -> Page<EventCard> {
        var variables: [String: JSONValue] = ["first": .int(pageSize), "from": .string(day.iso)]
        if let cursor { variables["after"] = .string(cursor) }
        return try await api.perform(Operations.events, variables: variables).events.toDomain { $0.toDomain() }
    }

    func event(id: EventCard.ID) async throws -> Event {
        try await api.perform(Operations.event, variables: ["id": .string(id)]).event.toDomain()
    }
}

/// Las operaciones de Eventos. Su texto vive en `Data/Operations`.
enum Operations {
    static let events = GraphQLOperation<EventsResponse>("Events", bundle: .module)
    static let event = GraphQLOperation<EventDetailResponse>("Event", bundle: .module)
}
