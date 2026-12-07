import AmistadCore
import AmistadTestSupport
import XCTest
@testable import AmistadAPI

/// Respuesta de la operación de prueba `Operations/Ping.graphql`.
private struct PingData: Decodable, Sendable {
    let __typename: String
}

/// Las operaciones de la app viven en cada funcionalidad; el cliente se prueba con una propia.
private let ping = GraphQLOperation<PingData>("Ping", bundle: .module)

final class OperationDocumentTests: XCTestCase {
    func testEveryOperationLoadsAndIsNamedAfterItsFile() throws {
        let names = GraphQLDocuments.names(in: .module)
        XCTAssertEqual(names, ["Ping"])
        for name in names {
            let text = try GraphQLDocuments.text(named: name, in: .module)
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

    func testSha256HexVectors() {
        XCTAssertEqual(Hashing.sha256Hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(Hashing.sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // UTF-8, no UTF-16.
        XCTAssertEqual(Hashing.sha256Hex("ñ"), "024bb90888ca89a15a19e9bdd8c712bfb070465fce1ef25e43c170ea44fc5e5f")
    }

    func testMissingDocumentThrows() {
        XCTAssertThrowsError(try GraphQLDocuments.text(named: "NoExiste", in: .module))
        XCTAssertThrowsError(try GraphQLOperation<PingData>("NoExiste", bundle: .module).document())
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
            ping,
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
        XCTAssertEqual(body["operationName"], .string("Ping"))
        XCTAssertEqual(body["query"]?.stringValue, try GraphQLDocuments.text(named: "Ping", in: .module))
        XCTAssertEqual(body["query"]?.stringValue, "query Ping {\n  __typename\n}")
        XCTAssertEqual(body["variables"], .object(["first": .int(1)]))
    }

    func testPublicRequestHasNoAuthorization() async throws {
        let request = try await client(token: nil).makeRequest(
            ping,
            variables: [:],
            idempotencyKey: nil
        )
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
    }
}

/// Cuando la API rechaza el token de la sesión, el cliente avisa una vez y no reintenta.
final class TokenRejectionTests: XCTestCase {
    private final class RecordingTokens: AccessTokenProviding, @unchecked Sendable {
        let token: String?
        private let lock = NSLock()
        private var recorded: [String] = []

        init(token: String?) {
            self.token = token
        }

        var rejected: [String] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }

        func accessToken() async -> String? { token }

        func tokenRejected(_ token: String) async {
            record(token)
        }

        private func record(_ token: String) {
            lock.lock()
            recorded.append(token)
            lock.unlock()
        }
    }

    private func failure(_ code: String) -> Data {
        Data(#"{"errors":[{"message":"x","extensions":{"code":"\#(code)"}}]}"#.utf8)
    }

    func testUnauthenticatedReportsTheTokenOnceWithoutRetrying() async throws {
        let tokens = RecordingTokens(token: "abc")
        let api = RecordingAPI(responding: failure("unauthenticated"), tokenProvider: tokens)

        do {
            _ = try await api.client.perform(ping)
            XCTFail("debió fallar")
        } catch let error as APIError {
            XCTAssertTrue(error.isUnauthenticated)
        }

        XCTAssertEqual(tokens.rejected, ["abc"])
        XCTAssertEqual(api.requests.count, 1)
    }

    func testWithoutTokenNothingIsReported() async throws {
        let tokens = RecordingTokens(token: nil)
        let api = RecordingAPI(responding: failure("unauthenticated"), tokenProvider: tokens)
        _ = try? await api.client.perform(ping)
        XCTAssertEqual(tokens.rejected, [])
        XCTAssertNil(api.requests.first?.header("Authorization"))
    }

    func testOtherErrorsAreNotReported() async throws {
        let tokens = RecordingTokens(token: "abc")
        let api = RecordingAPI(responding: failure("forbidden"), tokenProvider: tokens)
        _ = try? await api.client.perform(ping)
        XCTAssertEqual(tokens.rejected, [])
        XCTAssertEqual(api.requests.count, 1)
    }

    func testTheDefaultIgnoresRejections() async {
        struct Silent: AccessTokenProviding {
            func accessToken() async -> String? { "abc" }
        }
        await Silent().tokenRejected("abc")
    }
}

final class DecodingTests: XCTestCase {
    func testServerErrorsWinOverStatus() {
        let json = #"{"errors":[{"message":"x","extensions":{"code":"unauthenticated","requestId":"r1"}}]}"#
        XCTAssertThrowsError(try GraphQLClient.decode(PingData.self, from: Data(json.utf8), status: 401)) { error in
            let apiError = error as? APIError
            XCTAssertEqual(apiError?.code, "unauthenticated")
            XCTAssertEqual(apiError?.isUnauthenticated, true)
        }
    }

    func testHttpErrorWithoutBody() {
        XCTAssertThrowsError(try GraphQLClient.decode(PingData.self, from: Data("<html>".utf8), status: 502)) { error in
            guard case .http(let status)? = error as? APIError else {
                return XCTFail("Se esperaba .http, llegó \(error)")
            }
            XCTAssertEqual(status, 502)
        }
    }

    func testNullDataIsEmptyResponse() {
        XCTAssertThrowsError(try GraphQLClient.decode(PingData.self, from: Data(#"{"data":null}"#.utf8), status: 200)) { error in
            guard case .emptyResponse? = error as? APIError else {
                return XCTFail("Se esperaba .emptyResponse, llegó \(error)")
            }
        }
    }

    func testWrongShapeIsDecodingError() {
        XCTAssertThrowsError(try GraphQLClient.decode(PingData.self, from: Data(#"{"data":{"x":1}}"#.utf8), status: 200)) { error in
            guard case .decoding? = error as? APIError else {
                return XCTFail("Se esperaba .decoding, llegó \(error)")
            }
        }
    }
}

final class AppErrorConversionTests: XCTestCase {
    func testServerCodesBecomeReasons() {
        let cases: [(String, AppError.Reason)] = [
            ("unauthenticated", .unauthenticated),
            ("maintenance", .maintenance),
            ("update_required", .updateRequired),
            ("not_found", .failed),
        ]
        for (code, reason) in cases {
            let error = AppError(APIError.server([ServerError(message: "x", code: code)]))
            XCTAssertEqual(error.reason, reason, code)
            XCTAssertEqual(error.code, code)
        }
    }

    func testTransportIsOfflineAndTheRestFailed() {
        XCTAssertEqual(AppError(APIError.transport(URLError(.timedOut))).reason, .offline)
        XCTAssertEqual(AppError(APIError.http(status: 500)).reason, .failed)
        XCTAssertEqual(AppError(APIError.emptyResponse).reason, .failed)
        XCTAssertEqual(AppError(APIError.decoding("x")).reason, .failed)
        XCTAssertEqual(AppError(APIError.missingDocument("x")).reason, .failed)
    }

    func testMessageIsTheOneThePersonSees() {
        XCTAssertEqual(APIError.transport(URLError(.notConnectedToInternet)).localizedDescription, AppError(.offline).message)
    }
}

final class ValueTests: XCTestCase {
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

    func testWireFormatsBecomeCoreValues() throws {
        struct Wire: Decodable {
            let day: DayDTO
            let text: LocalizedTextDTO
            let page: PageDTO<Int>
        }
        let json = #"{"data":{"day":"2026-12-13","text":{"es":"Hola","en":null},"page":{"nodes":[1,2],"pageInfo":{"endCursor":"c","hasNextPage":true}}}}"#
        let wire = try GraphQLClient.decode(Wire.self, from: Data(json.utf8), status: 200)
        XCTAssertEqual(wire.day.value, CalendarDay(year: 2026, month: 12, day: 13))
        XCTAssertEqual(wire.text.toDomain(), LocalizedText(es: "Hola", en: nil))
        XCTAssertEqual(wire.page.toDomain { $0 * 10 }, Page(nodes: [10, 20], pageInfo: PageInfo(endCursor: "c", hasNextPage: true)))

        let bad = #"{"data":{"day":"pronto","text":{"es":"x","en":null},"page":{"nodes":[],"pageInfo":{"endCursor":null,"hasNextPage":false}}}}"#
        XCTAssertThrowsError(try GraphQLClient.decode(Wire.self, from: Data(bad.utf8), status: 200))
    }
}
