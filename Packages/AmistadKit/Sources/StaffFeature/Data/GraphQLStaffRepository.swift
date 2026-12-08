import AmistadAPI
import AmistadCore
import Foundation

/// Servidores contra la API de GraphQL. Ninguna de estas operaciones pide `Idempotency-Key`: pedir acceso dos veces
/// regresa la misma solicitud pendiente, y las demás solo leen.
struct GraphQLStaffRepository: StaffRepository, RosterRepository {
    let api: GraphQLClient

    func me() async throws -> StaffProfile {
        try await api.perform(Operations.staffMe).toDomain()
    }

    func assignments(on date: CalendarDay) async throws -> [StaffAssignment] {
        try await api.perform(Operations.staffAssignments, variables: ["date": .string(date.iso)]).toDomain()
    }

    func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        var input: [String: JSONValue] = [:]
        if let eventId { input["eventId"] = .string(eventId) }
        if let permission, permission != .unknown { input["permission"] = .string(permission.rawValue) }
        return try await api.perform(Operations.staffRequestAccess, variables: ["input": .object(input)])
            .staffRequestAccess.toDomain()
    }

    func search(eventId: String, query: String) async throws -> [RosterRegistration] {
        try await api.perform(Operations.staffSearch, variables: ["eventId": .string(eventId), "query": .string(query)])
            .staffSearch.map { $0.toDomain() }
    }

    func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage {
        var variables: [String: JSONValue] = ["eventId": .string(eventId), "first": .int(first)]
        if let cursor { variables["after"] = .string(cursor) }
        if let since { variables["since"] = .string(Self.dateTime(since)) }
        return try await api.perform(Operations.staffRoster, variables: variables).toDomain()
    }

    /// Una hora como la lee la API (`DateTime`): ISO 8601 en UTC, con milisegundos.
    static func dateTime(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: date)
    }
}

/// Las operaciones de Servidores. Su texto vive en `Data/Operations`.
enum Operations {
    static let staffMe = GraphQLOperation<StaffMeResponse>("StaffMe", bundle: .module)
    static let staffAssignments = GraphQLOperation<StaffAssignmentsResponse>("StaffAssignments", bundle: .module)
    static let staffRequestAccess = GraphQLOperation<StaffRequestAccessResponse>("StaffRequestAccess", bundle: .module)
    static let staffRoster = GraphQLOperation<StaffRosterResponse>("StaffRoster", bundle: .module)
    static let staffSearch = GraphQLOperation<StaffSearchResponse>("StaffSearch", bundle: .module)
}
