import AmistadCore
import AmistadTestSupport
import Foundation
import XCTest
@testable import AmistadAPI

/// Respuesta de la operación de prueba `Operations/Ping.graphql`.
private struct Pong: Decodable, Sendable {
    let __typename: String
}

private let ping = GraphQLOperation<Pong>("Ping", bundle: .module)

/// Lo que la API dice antes de ejecutar (mantenimiento, versión obligatoria, demasiados intentos) llega a la app con
/// el mensaje del panel, la tienda y cuánto esperar.
final class GatesAndLimitsTests: XCTestCase {
    /// Lo que el cliente avisa de las compuertas, en orden.
    private final class Signals: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [AppError?] = []

        func add(_ error: AppError?) {
            lock.lock()
            recorded.append(error)
            lock.unlock()
        }

        var all: [AppError?] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }
    }

    private static let maintenance = Data(#"""
    {"errors":[{"message":"Volvemos a las 8","extensions":{"code":"maintenance","requestId":"r1","localizedMessage":{"es":"Volvemos a las 8","en":"Back at 8"}}}]}
    """#.utf8)

    private static func updateRequired(store: String) -> Data {
        Data(#"""
        {"errors":[{"message":"Actualiza","extensions":{"code":"update_required","minVersion":"2.0.0","currentVersion":"1.2.3","storeUrl":"\#(store)","localizedMessage":{"es":"Ya salió la versión 2","en":null}}}]}
        """#.utf8)
    }

    private static let rateLimited = Data(#"{"errors":[{"message":"x","extensions":{"code":"rate_limited"}}]}"#.utf8)
    private static let pong = Data(#"{"data":{"__typename":"Query"}}"#.utf8)

    private func failure(_ api: RecordingAPI) async -> AppError? {
        do {
            _ = try await api.client.perform(ping)
            return nil
        } catch {
            return AppError(error)
        }
    }

    func testMaintenanceCarriesThePanelMessage() async throws {
        let api = RecordingAPI(respondHTTP: { _ in (503, Self.maintenance) })
        let failed = await failure(api)
        let error = try XCTUnwrap(failed)
        XCTAssertEqual(error.reason, .maintenance)
        XCTAssertEqual(error.serverMessage, "Volvemos a las 8")
        XCTAssertEqual(error.message, "Volvemos a las 8")
        XCTAssertEqual(error.symbol, "wrench.and.screwdriver")
    }

    func testUpdateRequiredCarriesTheStoreAndTheMessage() async throws {
        let api = RecordingAPI(respondHTTP: { _ in (426, Self.updateRequired(store: "https://apps.apple.com/app/id123")) })
        let failed = await failure(api)
        let error = try XCTUnwrap(failed)
        XCTAssertEqual(error.reason, .updateRequired)
        XCTAssertEqual(error.storeURL, URL(string: "https://apps.apple.com/app/id123"))
        XCTAssertEqual(error.message, "Ya salió la versión 2")
    }

    func testAStoreLinkThatIsNotTheWebIsNotOpened() async throws {
        for store in ["javascript:alert(1)", "http://apps.apple.com/app/id1", "apps.apple.com/app/id1", ""] {
            let api = RecordingAPI(respondHTTP: { _ in (426, Self.updateRequired(store: store)) })
            let failed = await failure(api)
        let error = try XCTUnwrap(failed)
            XCTAssertNil(error.storeURL, store)
            XCTAssertEqual(error.reason, .updateRequired)
        }
    }

    func testRateLimitedSaysHowLongToWait() async throws {
        let api = RecordingAPI(respondFile: { _ in RecordedResponse(status: 429, body: Self.rateLimited, headers: ["Retry-After": "30"]) })
        let failed = await failure(api)
        let error = try XCTUnwrap(failed)
        XCTAssertEqual(error.code, "rate_limited")
        XCTAssertEqual(error.retryAfter, 30)
        XCTAssertEqual(error.message, "Demasiados intentos. Espera 30 segundos e inténtalo de nuevo.")
        XCTAssertEqual(error.symbol, "hourglass")
    }

    func testRateLimitedWithoutHeaderAsksForAMoment() async throws {
        let api = RecordingAPI(respondHTTP: { _ in (429, Self.rateLimited) })
        let failed = await failure(api)
        let error = try XCTUnwrap(failed)
        XCTAssertNil(error.retryAfter)
        XCTAssertEqual(error.message, "Demasiados intentos. Espera un momento.")
    }

    func testTheGatesAreReportedAndCleared() async {
        let signals = Signals()
        let answers = Answers([(503, Self.maintenance), (200, Self.rateLimited), (200, Self.pong)])
        let api = RecordingAPI(gateObserver: { signals.add($0) }, respondFile: { _ in
            let (status, body) = answers.next()
            return RecordedResponse(status: status, body: body)
        })

        _ = await failure(api)
        _ = await failure(api)
        _ = await failure(api)

        let all = signals.all
        XCTAssertEqual(all.count, 3)
        guard all.count == 3 else { return }
        XCTAssertEqual(all.first??.reason, .maintenance)
        XCTAssertEqual(all.first??.serverMessage, "Volvemos a las 8")
        // Un error que no es de las compuertas y una respuesta buena: el servidor ya atiende.
        XCTAssertNil(all[1])
        XCTAssertNil(all[2])
    }

    func testWithoutAnAnswerTheGatesAreNotReported() async {
        let signals = Signals()
        let api = RecordingAPI(gateObserver: { signals.add($0) }, respondFile: { _ in RecordedResponse(status: 502, body: Data("<html>".utf8)) })
        _ = await failure(api)
        XCTAssertTrue(signals.all.isEmpty)
    }

    /// Respuestas en orden, una por petición.
    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: [(Int, Data)]

        init(_ answers: [(Int, Data)]) {
            pending = answers
        }

        func next() -> (Int, Data) {
            lock.lock()
            defer { lock.unlock() }
            return pending.isEmpty ? (200, Data()) : pending.removeFirst()
        }
    }
}
