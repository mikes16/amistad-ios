import XCTest
@testable import AmistadAPI

final class OperationDocumentTests: XCTestCase {
    func testEveryOperationLoadsAndIsNamedAfterItsFile() throws {
        XCTAssertFalse(GraphQLDocuments.names.isEmpty)
        for name in GraphQLDocuments.names {
            let text = try GraphQLDocuments.text(named: name)
            XCTAssertTrue(
                text.hasPrefix("query \(name)") || text.hasPrefix("mutation \(name)"),
                "\(name).graphql debe empezar con la operación \(name)"
            )
            XCTAssertEqual(text, text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func testDocumentIdIsSha256Hex() {
        XCTAssertEqual(
            GraphQLDocuments.id(of: "query Me { me { personId } }").count,
            64
        )
        XCTAssertEqual(
            GraphQLDocuments.id(of: "abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testMissingDocumentThrows() {
        XCTAssertThrowsError(try GraphQLDocuments.text(named: "NoExiste"))
    }
}

final class RequestTests: XCTestCase {
    private struct FixedToken: AccessTokenProviding {
        let token: String?
        func accessToken() async -> String? { token }
    }

    private func client(token: String?) -> GraphQLClient {
        GraphQLClient(
            configuration: APIConfiguration(
                endpoint: URL(string: "https://api.example.org/graphql")!,
                app: .amistad,
                appVersion: "1.2.3"
            ),
            tokenProvider: FixedToken(token: token)
        )
    }

    func testRequestCarriesAppHeadersAndExactDocument() async throws {
        let key = UUID()
        let request = try await client(token: "abc").makeRequest(
            GraphQLOperation<MeData>("Me"),
            variables: ["first": .int(1)],
            idempotencyKey: key
        )
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App"), "amistad")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Platform"), "ios")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App-Version"), "1.2.3")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Idempotency-Key"), key.uuidString.lowercased())

        let body = try JSONDecoder().decode(JSONValue.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(body["operationName"], .string("Me"))
        XCTAssertEqual(body["query"]?.stringValue, try GraphQLDocuments.text(named: "Me"))
        XCTAssertEqual(body["variables"], .object(["first": .int(1)]))
    }

    func testPublicRequestHasNoAuthorization() async throws {
        let request = try await client(token: nil).makeRequest(
            GraphQLOperation<MeData>("Me"),
            variables: [:],
            idempotencyKey: nil
        )
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
    }
}

final class DecodingTests: XCTestCase {
    func testServerErrorsWinOverStatus() {
        let json = #"{"errors":[{"message":"x","extensions":{"code":"unauthenticated","requestId":"r1"}}]}"#
        XCTAssertThrowsError(try GraphQLClient.decode(MeData.self, from: Data(json.utf8), status: 401)) { error in
            let apiError = error as? APIError
            XCTAssertEqual(apiError?.code, "unauthenticated")
            XCTAssertEqual(apiError?.isUnauthenticated, true)
        }
    }

    func testHttpErrorWithoutBody() {
        XCTAssertThrowsError(try GraphQLClient.decode(MeData.self, from: Data("<html>".utf8), status: 502)) { error in
            guard case .http(let status)? = error as? APIError else {
                return XCTFail("Se esperaba .http, llegó \(error)")
            }
            XCTAssertEqual(status, 502)
        }
    }

    func testNullDataIsEmptyResponse() {
        XCTAssertThrowsError(try GraphQLClient.decode(MeData.self, from: Data(#"{"data":null}"#.utf8), status: 200)) { error in
            guard case .emptyResponse? = error as? APIError else {
                return XCTFail("Se esperaba .emptyResponse, llegó \(error)")
            }
        }
    }

    func testHomeFeedDecodes() throws {
        let feed = try GraphQLClient.decode(HomeFeed.self, from: Data(Fixtures.home.utf8), status: 200)

        XCTAssertFalse(feed.live.isLive)
        XCTAssertEqual(feed.live.nextGathering?.eventId, "ev_1")
        XCTAssertEqual(feed.live.nextGathering?.startsAt, APIDate.parse("2026-12-13T17:00:00Z"))

        XCTAssertNil(feed.announcements.unreadCount)
        XCTAssertEqual(feed.announcements.nodes.first?.title.es, "Cambio de horario")
        XCTAssertNil(feed.announcements.nodes.first?.read)

        XCTAssertEqual(feed.messages.nodes.first?.kind, .message)
        XCTAssertEqual(feed.messages.nodes.first?.durationSeconds, 2520)
        XCTAssertEqual(feed.seriesList.nodes.first?.itemCount, 6)

        let event = try XCTUnwrap(feed.events.nodes.first)
        XCTAssertEqual(event.startsOn, CalendarDay(year: 2026, month: 12, day: 13))
        XCTAssertEqual(event.status, .published)
        XCTAssertEqual(event.type, .unknown, "Un tipo que esta versión no conoce no rompe la lista")
        XCTAssertTrue(event.isGeneralMeeting)
        XCTAssertEqual(event.location?.mapsUrl, "https://maps.example.org/amistad")

        XCTAssertEqual(feed.groups.nodes.first?.type, .smallGroup)
        XCTAssertEqual(feed.config.home.sections, ["announcement", "nextGathering"])
        XCTAssertEqual(feed.config.update?.required, false)
        XCTAssertEqual(feed.config.setting("giving")?["clabe"], .string("012345678901234567"))
    }

    func testHomeMinePicksNextConfirmedRegistration() throws {
        let json = #"""
        {"data":{"me":{"personId":"p1","name":"Ana Lucía Torres","email":null,"phone":null,"language":"es","hasStaffAccess":false,"hasPanelAccess":false},
        "registrations":[
          {"id":"r0","status":"pending_payment","balanceDue":5000,"event":{"id":"e0","startsOn":"2026-12-10","endsOn":"2026-12-10","cancelled":false,"title":{"es":"Cena","en":null}},"tickets":[]},
          {"id":"r1","status":"confirmed","balanceDue":0,"event":{"id":"e1","startsOn":"2026-12-12","endsOn":"2026-12-12","cancelled":false,"title":{"es":"Noche de adoración","en":null}},
           "tickets":[{"id":"t1","kind":"ticket","status":"active","code":"AMS1.k.r.s","sessionStartsAt":"2026-12-12T19:00:00-06:00"},{"id":"t2","kind":"pass","status":"void","code":"AMS1.k.r.x","sessionStartsAt":null}]}
        ]}}
        """#
        let mine = try GraphQLClient.decode(HomeMine.self, from: Data(json.utf8), status: 200)
        XCTAssertEqual(mine.me.firstName, "Ana")
        XCTAssertEqual(mine.nextRegistration?.id, "r1")
        XCTAssertEqual(mine.nextRegistration?.activeTickets.map(\.id), ["t1"])
        XCTAssertEqual(mine.registrations.first?.status, .pendingPayment)
    }
}

final class ValueTests: XCTestCase {
    func testCalendarDay() {
        let day = CalendarDay(iso: "2026-12-07")
        XCTAssertEqual(day, CalendarDay(year: 2026, month: 12, day: 7))
        XCTAssertEqual(day?.iso, "2026-12-07")
        XCTAssertNil(CalendarDay(iso: "hoy"))
        XCTAssertLessThan(CalendarDay(year: 2026, month: 12, day: 7), CalendarDay(year: 2027, month: 1, day: 1))
    }

    func testCalendarDayUsesChurchTimeZone() throws {
        // 03:30 UTC del 8 de diciembre todavía es 7 de diciembre en Saltillo.
        let instant = try XCTUnwrap(APIDate.parse("2026-12-08T03:30:00Z"))
        XCTAssertEqual(CalendarDay(instant).iso, "2026-12-07")
    }

    func testDateTimeWithOffsetAndWithMilliseconds() {
        XCTAssertNotNil(APIDate.parse("2026-12-12T18:00:00-06:00"))
        XCTAssertNotNil(APIDate.parse("2026-12-12T18:00:00.000Z"))
        XCTAssertNil(APIDate.parse("mañana"))
    }

    func testJSONValueRoundTrip() throws {
        let value: JSONValue = .object(["a": .array([.int(1), .double(1.5), .bool(true), .null]), "b": .string("x")])
        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: data), value)
    }
}
