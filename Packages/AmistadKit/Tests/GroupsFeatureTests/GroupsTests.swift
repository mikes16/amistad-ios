import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import AmistadAPI
@testable import GroupsFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

func group(
    _ id: String,
    _ name: String = "Grupo",
    type: GroupType = .smallGroup,
    zone: String? = nil,
    weekday: Int? = 3,
    time: String? = "20:00",
    place: String? = nil,
    leader: String? = nil
) -> GroupSummary {
    GroupSummary(id: id, name: name, type: type, zone: zone, weekday: weekday, time: time, place: place, leaderName: leader)
}

@Suite("Grupos: operaciones y mapeo")
struct GroupsMappingTests {
    @Test func operationsShipWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.groups.bundle) == ["Group", "Groups", "RequestToJoinGroup"])
        #expect(try Operations.groups.document().hasPrefix("query Groups("))
        #expect(try Operations.group.document().hasPrefix("query Group("))
        #expect(try Operations.requestToJoinGroup.document().hasPrefix("mutation RequestToJoinGroup("))
    }

    @Test func directoryResponsesMap() throws {
        let full = try response("Groups.full", as: GroupsResponse.self).groups.toDomain { $0.toDomain() }
        let group = try #require(full.nodes.first)
        #expect(group.type == .class)
        #expect(group.weekday == 1)
        #expect(group.zone != nil)

        let minimal = try response("Groups.minimal", as: GroupsResponse.self).groups.toDomain { $0.toDomain() }
        #expect(minimal.nodes.count == 1)
        let bare = try #require(minimal.nodes.first)
        #expect(bare.zone == nil)
        #expect(bare.weekday == nil)
        #expect(bare.time == nil)
        #expect(bare.place == nil)
        #expect(bare.leaderName == nil)
    }

    @Test func anUnknownTypeIsRecognized() {
        let dto = GroupDTO(id: "g", name: "Retiro", type: "retreat", zone: nil, weekday: nil, time: nil, place: nil, leaderName: nil)
        #expect(dto.toDomain().type == .unknown)
        #expect(dto.toDomain().type.title == "Otros")
    }

    @Test func groupResponsesMap() throws {
        let full = try response("Group.full", as: GroupResponse.self).group.toDomain()
        #expect(full.group.id == "group_1")
        #expect(full.group.type == .class)
        #expect(full.group.leaderName != nil)
        #expect(full.group.place != nil)
        #expect(full.description?.es.isEmpty == false)
        #expect(full.description?.en != nil)

        let minimal = try response("Group.minimal", as: GroupResponse.self).group.toDomain()
        #expect(minimal.description == nil)
        #expect(minimal.group.leaderName == nil)
        #expect(minimal.group.weekday == nil)
    }

    @Test func joinResponsesMap() throws {
        #expect(try response("RequestToJoinGroup.full", as: RequestToJoinGroupResponse.self).requestToJoinGroup.message.isEmpty == false)
        #expect(try response("RequestToJoinGroup.minimal", as: RequestToJoinGroupResponse.self).requestToJoinGroup.message.isEmpty == false)
    }
}

@MainActor
@Suite("Grupos: directorio")
struct GroupsViewModelTests {
    @Test func loadsWithItsDayAndTime() async {
        let model = GroupsViewModel(repository: FakeGroupsRepository())
        #expect(model.state == .loading)

        await model.loadIfNeeded()

        #expect(model.rows.map(\.name) == ["Matrimonios Norte", "Alabanza"])
        #expect(model.rows[0].detail == "Miércoles · 8:00 p.m. · Grupos pequeños")
        #expect(model.rows[1].detail == "Jueves · 7:30 p.m. · Ministerios")
        #expect(model.rows[0].zone == "Norte")
        #expect(model.rows[1].zone == nil)
    }

    @Test func dayAndTimeWhenSomethingIsMissing() {
        #expect(GroupText.schedule(group("g", weekday: 7, time: "09:05")) == "Domingo · 9:05 a.m.")
        #expect(GroupText.schedule(group("g", weekday: 1, time: nil)) == "Lunes")
        #expect(GroupText.schedule(group("g", weekday: nil, time: "18:00")) == "6:00 p.m.")
        #expect(GroupText.schedule(group("g", weekday: 8, time: nil)) == nil, "Un día fuera de 1–7 no se inventa")
        #expect(GroupRow(group("g", type: .class, weekday: nil, time: nil)).detail == "Clases")
    }

    @Test func emptyAndErrorWithTheirOwnTexts() async {
        let empty = GroupsViewModel(repository: FakeGroupsRepository(groups: []))
        await empty.loadIfNeeded()
        #expect(empty.state == .empty)
        #expect(empty.emptyText == "Todavía no hay grupos")
        await empty.select(type: .class)
        #expect(empty.emptyText == "No hay clases por ahora")
        await empty.select(zone: "Norte")
        #expect(empty.emptyText == "No hay clases en la zona Norte")
        await empty.select(type: nil)
        #expect(empty.emptyText == "No hay grupos en la zona Norte")
        await empty.select(type: .other)
        #expect(empty.emptyText == "No hay otros grupos en la zona Norte")

        let failing = GroupsViewModel(repository: FakeGroupsRepository(failing: true))
        await failing.loadIfNeeded()
        #expect(failing.state == .failed(AppError(.offline)))
    }

    @Test func pagesUntilTheEnd() async {
        let repository = FakeGroupsRepository(pageSize: 1)
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        await model.loadMore()
        #expect(model.rows.count == 2)
        #expect(!model.hasMore)
        #expect(await repository.requestedCursors == [nil, "1"])
    }

    @Test func filtersAreSentAndThePageKeepsThem() async {
        let all = [
            group("g_1", "A", type: .smallGroup, zone: "Norte"),
            group("g_2", "B", type: .smallGroup, zone: "norte"),
            group("g_3", "C", type: .ministry, zone: "Sur"),
            group("g_4", "D", type: .smallGroup, zone: "Sur"),
        ]
        let repository = FakeGroupsRepository(groups: all, pageSize: 1)
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        await model.select(type: .smallGroup)
        await model.select(zone: "Norte")
        #expect(model.rows.map(\.id) == ["g_1"])
        await model.loadMore()
        #expect(model.rows.map(\.id) == ["g_1", "g_2"], "La zona se compara sin mayúsculas")
        let filters = await repository.requests.map(\.filter)
        #expect(filters == [
            .all,
            GroupFilter(type: .smallGroup),
            GroupFilter(type: .smallGroup, zone: "Norte"),
            GroupFilter(type: .smallGroup, zone: "Norte"),
        ])

        // El mismo filtro no vuelve a pedir.
        await model.select(type: .smallGroup)
        await model.select(zone: "Norte")
        #expect(await repository.requests.count == 4)
    }

    @Test func zonesComeFromTheGroupsThatArrived() async {
        let all = [
            group("g_1", "A", zone: "Sur"),
            group("g_2", "B", zone: "Norte"),
            group("g_3", "C", zone: "norte"),
            group("g_4", "D", zone: " "),
            group("g_5", "E", zone: "Centro"),
        ]
        let repository = FakeGroupsRepository(groups: all, pageSize: 3)
        let model = GroupsViewModel(repository: repository)
        await model.loadIfNeeded()
        #expect(model.zones == ["Norte", "Sur"], "En orden, sin repetir ni vacías")
        await model.loadMore()
        #expect(model.zones == ["Centro", "Norte", "Sur"], "Crece con lo que llega")

        // Con una zona elegida, las otras se siguen ofreciendo.
        await model.select(zone: "Sur")
        #expect(model.rows.map(\.id) == ["g_1"])
        #expect(model.zones == ["Centro", "Norte", "Sur"])
    }
}
