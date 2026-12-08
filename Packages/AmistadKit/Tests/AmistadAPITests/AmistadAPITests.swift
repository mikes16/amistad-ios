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

    func testSha256BytesAreTheSameHash() {
        XCTAssertEqual(Hashing.sha256(Data("abc".utf8)).map { String(format: "%02x", $0) }.joined(), Hashing.sha256Hex("abc"))
        XCTAssertEqual(Hashing.sha256(Data()).count, 32)
    }

    /// RFC 8032, §7.1, pruebas 1 y 2.
    func testEd25519Vectors() throws {
        func bytes(_ hex: String) -> Data {
            Data(stride(from: 0, to: hex.count, by: 2).map {
                UInt8(hex[hex.index(hex.startIndex, offsetBy: $0) ..< hex.index(hex.startIndex, offsetBy: $0 + 2)], radix: 16)!
            })
        }
        let key1 = bytes("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
        let signature1 = bytes("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")
        XCTAssertTrue(Signatures.isValidEd25519(signature: signature1, message: Data(), publicKey: key1))
        let key2 = bytes("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
        let signature2 = bytes("92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00")
        XCTAssertTrue(Signatures.isValidEd25519(signature: signature2, message: Data([0x72]), publicKey: key2))

        // Otro mensaje, otra llave, una firma cambiada o de otro largo, una llave que no es de 32 bytes: no.
        XCTAssertFalse(Signatures.isValidEd25519(signature: signature2, message: Data([0x73]), publicKey: key2))
        XCTAssertFalse(Signatures.isValidEd25519(signature: signature1, message: Data(), publicKey: key2))
        var changed = signature1
        changed[10] ^= 0x01
        XCTAssertFalse(Signatures.isValidEd25519(signature: changed, message: Data(), publicKey: key1))
        XCTAssertFalse(Signatures.isValidEd25519(signature: signature1.dropLast(), message: Data(), publicKey: key1))
        XCTAssertFalse(Signatures.isValidEd25519(signature: signature1, message: Data(), publicKey: key1.dropLast()))
    }

    func testMissingDocumentThrows() {
        XCTAssertThrowsError(try GraphQLDocuments.text(named: "NoExiste", in: .module))
        XCTAssertThrowsError(try GraphQLOperation<PingData>("NoExiste", bundle: .module).document())
    }
}

final class RequestTests: XCTestCase {
    private let client = GraphQLClient(
        configuration: APIConfiguration(
            endpoint: URL(string: "https://api.example.org/graphql")!,
            app: .amistad,
            appVersion: "1.2.3"
        )
    )

    func testRequestCarriesAppHeadersAndExactDocument() throws {
        let key = UUID()
        let request = try client.makeRequest(
            ping,
            variables: ["first": .int(1)],
            idempotencyKey: key,
            token: .bearer("abc")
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

    func testATimeoutIsOnlySetWhenAsked() async throws {
        let api = RecordingAPI(responding: Data(#"{"data":{"__typename":"Query"}}"#.utf8))
        _ = try await api.client.perform(ping)
        _ = try await api.client.perform(ping, timeout: 120)
        XCTAssertEqual(api.requests.map(\.timeout), [60, 120], "Sin pedirlo, lo de siempre de URLRequest")
    }

    func testWithoutTokenThereIsNoAuthorization() throws {
        for token in [AccessToken.signedOut, .unavailable] {
            let request = try client.makeRequest(ping, variables: [:], idempotencyKey: nil, token: token)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Idempotency-Key"))
        }
    }

    // MARK: - Archivos

    func testAFileIsAskedOfTheAPIUnderItsRootWithTheAppHeaders() throws {
        let request = try client.makeFileRequest(path: "files/tickets/t_1/pass.pkpass", token: .bearer("abc"))
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.org/files/tickets/t_1/pass.pkpass")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App"), "amistad")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Platform"), "ios")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App-Version"), "1.2.3")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")

        // Con la API bajo una carpeta, el archivo también.
        let nested = GraphQLClient(configuration: APIConfiguration(
            endpoint: URL(string: "https://api.example.org/v1/graphql")!,
            app: .servidores,
            appVersion: "2.0"
        ))
        let inFolder = try nested.makeFileRequest(path: "files/x.pkpass", token: .signedOut)
        XCTAssertEqual(inFolder.url?.absoluteString, "https://api.example.org/v1/files/x.pkpass")
        XCTAssertEqual(inFolder.value(forHTTPHeaderField: "X-App"), "servidores")
        XCTAssertNil(inFolder.value(forHTTPHeaderField: "Authorization"))

        // Con «/» al final de la dirección, lo mismo.
        let slash = GraphQLClient(configuration: APIConfiguration(
            endpoint: URL(string: "https://api.example.org/v1/graphql/")!,
            app: .amistad,
            appVersion: "2.0"
        ))
        XCTAssertEqual(try slash.makeFileRequest(path: "files/x.pkpass", token: .signedOut).url?.absoluteString, "https://api.example.org/v1/files/x.pkpass")

        // Y sin carpeta, en la raíz del mismo servidor.
        let bare = GraphQLClient(configuration: APIConfiguration(
            endpoint: URL(string: "https://api.example.org")!,
            app: .amistad,
            appVersion: "2.0"
        ))
        XCTAssertEqual(try bare.makeFileRequest(path: "files/x.pkpass", token: .signedOut).url?.absoluteString, "https://api.example.org/files/x.pkpass")
    }

    func testAFilePathThatCouldLeaveTheAPIIsNotAsked() {
        let paths = [
            "graphql", "/files/x", "files/../graphql", "files/./x", "files//x", "files/x/", "//otro.example/files/x",
            "https://otro.example/files/x", "files/https://otro.example/x", "files/%2E%2E/graphql", "files/a%2Fb",
            "files/a%5Cb", "files/a?b=1", "files/a#b", "files/a b", "files/a%2", "files/ñ",
        ]
        for path in paths {
            XCTAssertThrowsError(try client.makeFileRequest(path: path, token: .bearer("abc")), path) { error in
                guard case APIError.invalidPath(let rejected) = error else {
                    return XCTFail("\(path): \(error)")
                }
                XCTAssertEqual(rejected, path)
                XCTAssertEqual(AppError(error).reason, .failed)
            }
        }
    }

    func testAPathSegmentIsEncodedWhole() throws {
        XCTAssertEqual(GraphQLClient.pathSegment("t_1-a.b~c"), "t_1-a.b~c")
        XCTAssertEqual(GraphQLClient.pathSegment("a/b ñ?#%"), "a%2Fb%20%C3%B1%3F%23%25")
        let request = try client.makeFileRequest(path: "files/\(GraphQLClient.pathSegment("t 1ñ"))", token: .signedOut)
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.org/files/t%201%C3%B1")
    }
}

/// Cuando la API rechaza el token, el cliente le pregunta a la sesión qué hacer y repite la llamada a lo
/// más una vez.
final class TokenRejectionTests: XCTestCase {
    private final class ScriptedTokens: AccessTokenProviding, @unchecked Sendable {
        let token: AccessToken
        let decision: TokenRejection
        private let lock = NSLock()
        private var recorded: [String] = []

        init(token: AccessToken, decision: TokenRejection = .sessionEnded) {
            self.token = token
            self.decision = decision
        }

        var rejected: [String] {
            lock.lock()
            defer { lock.unlock() }
            return recorded
        }

        func accessToken() async -> AccessToken { token }

        func tokenRejected(_ token: String) async -> TokenRejection {
            lock.lock()
            recorded.append(token)
            lock.unlock()
            return decision
        }
    }

    private static func failure(_ code: String) -> Data {
        Data(#"{"errors":[{"message":"x","extensions":{"code":"\#(code)"}}]}"#.utf8)
    }

    private static let pong = Data(#"{"data":{"__typename":"Query"}}"#.utf8)

    private func reason(_ api: RecordingAPI) async -> AppError.Reason? {
        do {
            _ = try await api.client.perform(ping)
            return nil
        } catch {
            return AppError(error).reason
        }
    }

    func testARenewedSessionRepeatsTheSameRequestOnce() async throws {
        let tokens = ScriptedTokens(token: .bearer("viejo"), decision: .retry(with: "nuevo"))
        let api = RecordingAPI(tokenProvider: tokens) { request in
            request.header("Authorization") == "Bearer viejo" ? Self.failure("unauthenticated") : Self.pong
        }
        let key = UUID()

        let response = try await api.client.perform(ping, variables: ["first": .int(1)], idempotencyKey: key)

        XCTAssertEqual(response.__typename, "Query")
        XCTAssertEqual(tokens.rejected, ["viejo"])
        XCTAssertEqual(api.requests.count, 2)
        let original = try XCTUnwrap(api.requests.first)
        let retry = try XCTUnwrap(api.requests.last)
        XCTAssertEqual(original.header("Authorization"), "Bearer viejo")
        XCTAssertEqual(retry.header("Authorization"), "Bearer nuevo")
        // La misma petición, byte por byte, con la misma llave: la API no la ejecuta dos veces.
        XCTAssertEqual(retry.body, original.body)
        XCTAssertEqual(retry.headers(without: ["Authorization"]), original.headers(without: ["Authorization"]))
        XCTAssertEqual(retry.header("Idempotency-Key"), key.uuidString.lowercased())
    }

    func testARenewedTokenRejectedAgainIsUnverifiedWithoutAnotherRetry() async {
        let tokens = ScriptedTokens(token: .bearer("viejo"), decision: .retry(with: "nuevo"))
        let api = RecordingAPI(responding: Self.failure("unauthenticated"), tokenProvider: tokens)

        let reason = await reason(api)

        XCTAssertEqual(reason, .sessionUnverified)
        XCTAssertEqual(tokens.rejected, ["viejo"])
        XCTAssertEqual(api.requests.map { $0.header("Authorization") }, ["Bearer viejo", "Bearer nuevo"])
    }

    func testAnEndedSessionKeepsTheAPIError() async {
        let tokens = ScriptedTokens(token: .bearer("abc"), decision: .sessionEnded)
        let api = RecordingAPI(responding: Self.failure("unauthenticated"), tokenProvider: tokens)

        let reason = await reason(api)

        XCTAssertEqual(reason, .unauthenticated)
        XCTAssertEqual(tokens.rejected, ["abc"])
        XCTAssertEqual(api.requests.count, 1)
    }

    func testAnUnverifiedSessionFailsWithoutRetrying() async {
        let tokens = ScriptedTokens(token: .bearer("abc"), decision: .unverified)
        let api = RecordingAPI(responding: Self.failure("unauthenticated"), tokenProvider: tokens)

        let reason = await reason(api)

        XCTAssertEqual(reason, .sessionUnverified)
        XCTAssertEqual(tokens.rejected, ["abc"])
        XCTAssertEqual(api.requests.count, 1)
    }

    func testWithASessionButNoTokenTheRejectionIsUnverified() async {
        let tokens = ScriptedTokens(token: .unavailable)
        let api = RecordingAPI(responding: Self.failure("unauthenticated"), tokenProvider: tokens)

        let reason = await reason(api)

        XCTAssertEqual(reason, .sessionUnverified)
        XCTAssertEqual(tokens.rejected, [])
        XCTAssertNil(api.requests.first?.header("Authorization"))
    }

    func testWithoutSessionTheAPIErrorStays() async {
        let tokens = ScriptedTokens(token: .signedOut)
        let api = RecordingAPI(responding: Self.failure("unauthenticated"), tokenProvider: tokens)

        let reason = await reason(api)

        XCTAssertEqual(reason, .unauthenticated)
        XCTAssertEqual(tokens.rejected, [])
        XCTAssertNil(api.requests.first?.header("Authorization"))
    }

    func testAuthUnavailableNeitherRenewsNorEndsTheSession() async {
        // HTTP 503 con `auth_unavailable`: la API no pudo comprobar ningún token (el servicio de inicio de sesión no le
        // dio sus llaves). No es la sesión: no se pide renovar ni se da por terminada; falla como «no se pudo
        // verificar» y se reintenta.
        let tokens = ScriptedTokens(token: .bearer("abc"), decision: .sessionEnded)
        let api = RecordingAPI(tokenProvider: tokens, respondHTTP: { _ in (503, Self.failure("auth_unavailable")) })

        let reason = await reason(api)

        XCTAssertEqual(reason, .sessionUnverified)
        XCTAssertEqual(tokens.rejected, [], "Ni renovar ni terminar la sesión")
        XCTAssertEqual(api.requests.count, 1, "Sin repetir la llamada")
    }

    func testOtherErrorsAreNotReported() async {
        let tokens = ScriptedTokens(token: .bearer("abc"))
        let api = RecordingAPI(responding: Self.failure("forbidden"), tokenProvider: tokens)
        _ = await reason(api)
        XCTAssertEqual(tokens.rejected, [])
        XCTAssertEqual(api.requests.count, 1)
    }

    func testAFilePathThatCouldLeaveTheAPISendsNothing() async {
        let api = RecordingAPI(responding: Self.pong, tokenProvider: ScriptedTokens(token: .bearer("abc")))
        do {
            _ = try await api.client.file(at: "files/../graphql")
            XCTFail("Se pidió")
        } catch {
            XCTAssertEqual(AppError(error).reason, .failed)
        }
        XCTAssertTrue(api.requests.isEmpty, "Ni el token ni nada salió")
    }

    func testAFileRejectedForItsTokenIsRetriedLikeAnyCall() async throws {
        let tokens = ScriptedTokens(token: .bearer("viejo"), decision: .retry(with: "nuevo"))
        let api = RecordingAPI(tokenProvider: tokens, respondFile: { request in
            request.header("Authorization") == "Bearer viejo"
                ? RecordedResponse(status: 401, body: Self.failure("unauthenticated"))
                : RecordedResponse(body: Data("archivo".utf8), contentType: "application/vnd.apple.pkpass")
        })

        let file = try await api.client.file(at: "files/x.pkpass")

        XCTAssertEqual(file.data, Data("archivo".utf8))
        XCTAssertEqual(file.contentType, "application/vnd.apple.pkpass")
        XCTAssertEqual(api.requests.map { $0.header("Authorization") }, ["Bearer viejo", "Bearer nuevo"])
    }

    func testTheDefaultEndsTheSession() async {
        struct Silent: AccessTokenProviding {
            func accessToken() async -> AccessToken { .bearer("abc") }
        }
        let decision = await Silent().tokenRejected("abc")
        XCTAssertEqual(decision, .sessionEnded)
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

    func testValidationFieldsComeWithTheError() {
        // Como la manda la API (`AppError.validation`): los datos en `extensions.fields`, en su orden. Un renglón que
        // no se entiende se ignora; el primero de cada dato es el que se muestra.
        let json = #"""
        {"errors":[{"message":"Datos inválidos","extensions":{"code":"validation_failed","requestId":"r1","fields":[
          {"field":"input.name","message":"Escribe el nombre."},
          {"field":"input.birthDate"},
          {"field":"input.name","message":"El nombre es demasiado largo."},
          {"field":"input.birthDate","message":"La fecha de nacimiento no es válida."}
        ]}}]}
        """#
        XCTAssertThrowsError(try GraphQLClient.decode(PingData.self, from: Data(json.utf8), status: 200)) { error in
            guard case .server(let errors)? = error as? APIError else {
                return XCTFail("Se esperaba .server, llegó \(error)")
            }
            XCTAssertEqual(errors.first?.fields, [
                ServerError.FieldError(field: "input.name", message: "Escribe el nombre."),
                ServerError.FieldError(field: "input.name", message: "El nombre es demasiado largo."),
                ServerError.FieldError(field: "input.birthDate", message: "La fecha de nacimiento no es válida."),
            ])
            XCTAssertEqual((error as? APIError)?.fieldMessages, [
                "input.name": "Escribe el nombre.",
                "input.birthDate": "La fecha de nacimiento no es válida.",
            ])
        }
    }

    func testOnlyValidationErrorsHaveFieldMessages() {
        let fields = [ServerError.FieldError(field: "personId", message: "x")]
        let other = APIError.server([ServerError(message: "x", code: "not_found", fields: fields)])
        XCTAssertEqual(other.fieldMessages, [:])
        XCTAssertEqual(APIError.transport(URLError(.timedOut)).fieldMessages, [:])
        let validation = APIError.server([ServerError(message: "x", code: "validation_failed", fields: fields)])
        XCTAssertEqual(validation.fieldMessages, ["personId": "x"])
    }

    func testAnErrorWithoutFieldsHasNone() throws {
        let json = #"{"errors":[{"message":"x","extensions":{"code":"validation_failed","fields":"nada"}}]}"#
        XCTAssertThrowsError(try GraphQLClient.decode(PingData.self, from: Data(json.utf8), status: 200)) { error in
            guard case .server(let errors)? = error as? APIError else {
                return XCTFail("Se esperaba .server, llegó \(error)")
            }
            XCTAssertEqual(errors.first?.code, "validation_failed")
            XCTAssertEqual(errors.first?.fields, [])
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
            ("auth_unavailable", .sessionUnverified),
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

    func testAnUnverifiedSessionHasItsOwnMessage() {
        let error = AppError(APIError.sessionUnverified)
        XCTAssertEqual(error.reason, .sessionUnverified)
        XCTAssertEqual(error.code, "unauthenticated")
        XCTAssertEqual(error.message, "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento.")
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
