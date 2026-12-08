@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Decodifica una respuesta de ejemplo con el DTO de su operación.
private func response<Response: Decodable>(_ name: String, as type: Response.Type) throws -> Response {
    try GraphQLClient.decode(Response.self, from: sample(name), status: 200)
}

@Suite("Servidores: lo que manda la API")
struct StaffMappingTests {
    @Test func myPermissionsRequestsAndKeys() throws {
        let full = try response("StaffMe.full", as: StaffMeResponse.self).toDomain()
        #expect(full.personId == "staffpersonref_1")
        #expect(full.name == "StaffPersonRef.name")
        let event = try #require(full.events.first)
        #expect(event.id == "staffeventgrants_1")
        #expect(event.startsOn == CalendarDay(year: 2026, month: 12, day: 13))
        let grant = try #require(event.grants.first)
        #expect(grant.permission == .boxOffice)
        #expect(grant.dayId != nil)
        #expect(grant.sessionId != nil)
        #expect(grant.expiresAt != nil)
        #expect(grant.grantedBy == "StaffPersonRef.name")
        let request = try #require(full.accessRequests.first)
        #expect(request.status == .approved)
        #expect(request.permission == .boxOffice)
        #expect(request.eventTitle != nil)
        #expect(full.ticketKeys.first?.isCurrent == true)

        let minimal = try response("StaffMe.minimal", as: StaffMeResponse.self).toDomain()
        #expect(minimal.events.first?.grants.first?.expiresAt == nil)
        #expect(minimal.events.first?.grants.first?.isEventWide == true)
        #expect(minimal.accessRequests.first?.eventId == nil)
        #expect(minimal.accessRequests.first?.permission == nil)
        #expect(minimal.accessRequests.first?.decidedAt == nil)
    }

    @Test func theEventsOfADate() throws {
        let full = try #require(try response("StaffAssignments.full", as: StaffAssignmentsResponse.self).toDomain().first)
        #expect(full.ticketing == .none)
        #expect(full.checkinMode == .perDay)
        #expect(full.credentials == [.badge])
        #expect(full.points == ["StaffAssignment.points"])
        #expect(full.days.first?.startTime == "StaffDayInfo.startTime")
        #expect(full.sessions.first?.title != nil)

        let minimal = try #require(try response("StaffAssignments.minimal", as: StaffAssignmentsResponse.self).toDomain().first)
        #expect(minimal.days.first?.startTime == nil)
        #expect(minimal.sessions.first?.title == nil)
        #expect(minimal.sessions.first?.endsAt == nil)
        #expect(minimal.sessions.first?.dayId == nil)
    }

    @Test func aRequest() throws {
        let full = try response("StaffRequestAccess.full", as: StaffRequestAccessResponse.self).staffRequestAccess.toDomain()
        #expect(full.status == .approved)
        let minimal = try response("StaffRequestAccess.minimal", as: StaffRequestAccessResponse.self).staffRequestAccess.toDomain()
        #expect(minimal.eventId == nil)
    }

    @Test func theListAndTheSearch() throws {
        let full = try response("StaffRoster.full", as: StaffRosterResponse.self).toDomain()
        #expect(full.endCursor != nil)
        #expect(full.hasNextPage)
        let registration = try #require(full.registrations.first)
        #expect(registration.status == .cancelled)
        #expect(registration.isGone)
        #expect(registration.paymentState == .free)
        #expect(registration.phoneLast4 == "StaffRosterRegistration.phoneLast4")
        #expect(registration.tickets.first?.codeHash == "StaffRosterTicket.codeHash")
        #expect(registration.tickets.first?.kind == .pass)
        #expect(registration.checkins.first?.point == "StaffRosterCheckin.point")
        #expect(registration.credentials.first?.kind == .badge)

        let minimal = try response("StaffRoster.minimal", as: StaffRosterResponse.self).toDomain()
        #expect(minimal.endCursor == nil)
        #expect(minimal.registrations.first?.phoneLast4 == nil)
        #expect(minimal.registrations.first?.tickets.first?.attendeeId == nil)
        #expect(minimal.registrations.first?.checkins.first?.point == nil)

        for name in ["StaffSearch.full", "StaffSearch.minimal"] {
            #expect(try response(name, as: StaffSearchResponse.self).staffSearch.count == 1)
        }
    }

    @Test func valuesThisVersionDoesNotKnowDoNotBreakTheList() throws {
        let json = #"""
        {"data":{"staffMe":{"person":{"id":"p","name":""},"events":[{"eventId":"e","title":{"es":"X","en":null},
          "startsOn":"2026-12-12","endsOn":"2026-12-12","grants":[{"id":"g","permission":"cocina","dayId":null,
          "sessionId":null,"expiresAt":null,"grantedBy":{"id":"q","name":""}}]}],"accessRequests":[{"id":"r",
          "eventId":null,"eventTitle":null,"permission":null,"status":"archivada","createdAt":"2026-12-01T10:00:00Z",
          "decidedAt":null}],"ticketKeys":[]}}}
        """#
        let profile = try GraphQLClient.decode(StaffMeResponse.self, from: Data(json.utf8), status: 200).toDomain()
        #expect(profile.events.first?.grants.first?.permission == .unknown)
        #expect(profile.accessRequests.first?.status == .unknown)
        // Un permiso que no se conoce no da acceso: no se sabe qué ofrecer.
        #expect(!profile.hasAccess(at: december12))
    }
}

@Suite("Servidores: repositorio real")
struct GraphQLStaffRepositoryTests {
    @Test func meAndTheEventsOfADate() async throws {
        let me = RecordingAPI(responding: try sample("StaffMe.full"))
        _ = try await StaffFeature.liveRepository(api: me.client).me()
        let meRequest = try #require(me.requests.first)
        #expect(meRequest.operationName == "StaffMe")
        #expect(meRequest.query == (try Operations.staffMe.document()))
        #expect(meRequest.variables == [:])

        let assignments = RecordingAPI(responding: try sample("StaffAssignments.full"))
        _ = try await StaffFeature.liveRepository(api: assignments.client).assignments(on: CalendarDay(year: 2026, month: 12, day: 12))
        let request = try #require(assignments.requests.first)
        #expect(request.operationName == "StaffAssignments")
        #expect(request.query == (try Operations.staffAssignments.document()))
        #expect(request.variables == ["date": .string("2026-12-12")], "La fecha de la iglesia, no la del teléfono")
        #expect([me, assignments].allSatisfy { $0.requests.allSatisfy { $0.header("Idempotency-Key") == nil } })
    }

    @Test func askingForAccessSendsOnlyWhatIsKnown() async throws {
        let api = RecordingAPI(responding: try sample("StaffRequestAccess.full"))
        let repository = StaffFeature.liveRepository(api: api.client)
        _ = try await repository.requestAccess(eventId: nil, permission: nil)
        _ = try await repository.requestAccess(eventId: "ev_1", permission: .checkin)
        _ = try await repository.requestAccess(eventId: "ev_1", permission: .unknown)
        let requests = api.requests
        #expect(requests.allSatisfy { $0.operationName == "StaffRequestAccess" && $0.header("Idempotency-Key") == nil })
        #expect(requests[0].query == (try Operations.staffRequestAccess.document()))
        #expect(requests[0].variables == ["input": .object([:])])
        #expect(requests[1].variables == ["input": .object(["eventId": .string("ev_1"), "permission": .string("checkin")])])
        #expect(requests[2].variables == ["input": .object(["eventId": .string("ev_1")])])
    }

    @Test func theListByPagesAndSince() async throws {
        let api = RecordingAPI(responding: try sample("StaffRoster.full"))
        let repository = StaffFeature.liveRepository(api: api.client)
        _ = try await repository.roster(eventId: "ev_1", first: 100, after: nil, since: nil)
        _ = try await repository.roster(eventId: "ev_1", first: 100, after: "c1", since: Date(timeIntervalSince1970: 1_797_000_000.123))
        let requests = api.requests
        #expect(requests.allSatisfy { $0.operationName == "StaffRoster" })
        #expect(requests[0].query == (try Operations.staffRoster.document()))
        #expect(requests[0].variables == ["eventId": .string("ev_1"), "first": .int(100)])
        #expect(requests[1].variables == [
            "eventId": .string("ev_1"), "first": .int(100), "after": .string("c1"),
            "since": .string("2026-12-11T14:40:00.123Z"),
        ])
    }

    @Test func searchingOnTheServer() async throws {
        let api = RecordingAPI(responding: try sample("StaffSearch.full"))
        let found = try await StaffFeature.liveRepository(api: api.client).search(eventId: "ev_1", query: "ana")
        #expect(found.count == 1)
        let request = try #require(api.requests.first)
        #expect(request.operationName == "StaffSearch")
        #expect(request.query == (try Operations.staffSearch.document()))
        #expect(request.variables == ["eventId": .string("ev_1"), "query": .string("ana")])
    }
}
