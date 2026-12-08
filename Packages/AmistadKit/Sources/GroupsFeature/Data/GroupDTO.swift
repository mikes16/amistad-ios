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

/// Respuesta de `Group`.
struct GroupResponse: Decodable, Sendable {
    let group: GroupDetailDTO
}

struct GroupDetailDTO: Decodable, Sendable {
    let id: String
    let name: String
    let type: String
    let description: LocalizedTextDTO?
    let leaderName: String?
    let place: String?
    let zone: String?
    let weekday: Int?
    let time: String?

    func toDomain() -> GroupDetail {
        GroupDetail(
            group: GroupDTO(
                id: id,
                name: name,
                type: type,
                zone: zone,
                weekday: weekday,
                time: time,
                place: place,
                leaderName: leaderName
            ).toDomain(),
            description: description?.toDomain()
        )
    }
}

/// Respuesta de `RequestToJoinGroup`.
struct RequestToJoinGroupResponse: Decodable, Sendable {
    let requestToJoinGroup: Received

    struct Received: Decodable, Sendable {
        let message: String
    }
}
