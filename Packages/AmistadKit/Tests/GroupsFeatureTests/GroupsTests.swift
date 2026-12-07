import AmistadCore
import Foundation
import Testing
@testable import AmistadAPI
@testable import GroupsFeature

/// Una respuesta de ejemplo de `Responses/`, generada del schema con scripts/operations/check_operations.mjs.
private func response<DTO: Decodable>(_ name: String, as type: DTO.Type) throws -> DTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Responses"))
    return try GraphQLClient.decode(DTO.self, from: Data(contentsOf: url), status: 200)
}

@Suite("Grupos: operaciones y mapeo")
struct GroupsMappingTests {
    @Test func operationShipsWithTheModule() throws {
        #expect(GraphQLDocuments.names(in: Operations.groups.bundle) == ["Groups"])
        #expect(try Operations.groups.document().hasPrefix("query Groups("))
    }

    @Test func responsesMap() throws {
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
}

@MainActor
@Suite("Grupos: directorio")
struct GroupsViewModelTests {
    @Test func loadsWithItsDetailLine() async {
        let model = GroupsViewModel(repository: FakeGroupsRepository())
        #expect(model.state == .loading)

        await model.load()

        #expect(model.rows.map(\.name) == ["Matrimonios Norte", "Alabanza"])
        #expect(model.rows[0].detail.hasPrefix("Miércoles · "))
        #expect(model.rows[0].detail.hasSuffix(" · Grupos pequeños"))
        #expect(model.rows[0].zone == "Norte")
        #expect(model.rows[1].zone == nil)
    }

    @Test func emptyAndError() async {
        let empty = GroupsViewModel(repository: FakeGroupsRepository(groups: []))
        await empty.load()
        #expect(empty.state == .empty)

        let failing = GroupsViewModel(repository: FakeGroupsRepository(failing: true))
        await failing.load()
        #expect(failing.state == .failed(AppError(.offline)))
    }

    @Test func pagesUntilTheEnd() async {
        let repository = FakeGroupsRepository(pageSize: 1)
        let model = GroupsViewModel(repository: repository)
        await model.load()
        await model.loadMore()
        #expect(model.rows.count == 2)
        #expect(await repository.requestedCursors == [nil, "1"])
    }
}
