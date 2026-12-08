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
        private var recorded: [GateSignal] = []

        func add(_ signal: GateSignal) {
            lock.lock()
            recorded.append(signal)
            lock.unlock()
        }

        var all: [GateSignal] {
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
        XCTAssertEqual(all[0].error?.reason, .maintenance)
        XCTAssertEqual(all[0].error?.serverMessage, "Volvemos a las 8")
        // Un error que no es de las compuertas y una respuesta buena: el servidor ya atiende.
        XCTAssertNil(all[1].error)
        XCTAssertNil(all[2].error)
        // Cada una con el orden en que salió.
        XCTAssertEqual(all.map(\.sent), [1, 2, 3])
    }

    /// El orden es el de cuando salió cada petición, no el de cuando llegó su respuesta: así la compuerta sabe que un
    /// 503 que llega después de una respuesta buena es viejo.
    func testTheOrderIsWhenTheRequestWentOutNotWhenItCameBack() async {
        let signals = Signals()
        let tokens = FirstTokenWaits()
        let api = RecordingAPI(tokenProvider: tokens, gateObserver: { signals.add($0) }, respondFile: { request in
            request.header("Authorization") == "Bearer primera"
                ? RecordedResponse(status: 503, body: Self.maintenance)
                : RecordedResponse(body: Self.pong)
        })
        let first = Task { () -> AppError? in
            do {
                _ = try await api.client.perform(ping)
                return nil
            } catch {
                return AppError(error)
            }
        }
        // La primera salió y espera su token; la segunda sale después y contesta antes.
        await tokens.first.requested()
        let second = await failure(api)
        XCTAssertNil(second)
        await tokens.first.answer(true)
        let late = await first.value
        XCTAssertEqual(late?.reason, .maintenance)
        let all = signals.all
        XCTAssertEqual(all.map(\.sent), [2, 1])
        XCTAssertEqual(all.map { $0.error?.reason }, [nil, .maintenance])
    }

    func testARequiredVersionIsReportedWithItsStore() async {
        let signals = Signals()
        let api = RecordingAPI(gateObserver: { signals.add($0) }, respondFile: { _ in
            RecordedResponse(status: 426, body: Self.updateRequired(store: "https://apps.apple.com/app/id9"))
        })
        _ = await failure(api)
        let all = signals.all
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.error?.reason, .updateRequired)
        XCTAssertEqual(all.first?.error?.storeURL, URL(string: "https://apps.apple.com/app/id9"))
        XCTAssertEqual(all.first?.error?.message, "Ya salió la versión 2")
    }

    func testWithoutAnAnswerTheGatesAreNotReported() async {
        let signals = Signals()
        let api = RecordingAPI(gateObserver: { signals.add($0) }, respondFile: { _ in RecordedResponse(status: 502, body: Data("<html>".utf8)) })
        _ = await failure(api)
        XCTAssertTrue(signals.all.isEmpty)
    }

    /// Respuestas en orden, una por petición.
    /// La primera petición espera su token hasta que la prueba lo suelta; las demás lo tienen de inmediato.
    private final class FirstTokenWaits: AccessTokenProviding, @unchecked Sendable {
        let first = Gate<Bool>()
        private let lock = NSLock()
        private var calls = 0

        func accessToken() async -> AccessToken {
            let isFirst = lock.withLock {
                calls += 1
                return calls == 1
            }
            guard isFirst else { return .bearer("otra") }
            _ = try? await first.wait()
            return .bearer("primera")
        }
    }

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
