import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Groups`.
struct GroupsResponse: Decodable, Sendable {
    let groups: PageDTO<GroupDTO>
}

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
