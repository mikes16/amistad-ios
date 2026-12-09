import AmistadAPI
import AmistadCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Un `GraphQLClient` que no sale a la red, para probar los repositorios reales.
///
/// Guarda cada petición tal como saldría (encabezados y cuerpo) y la contesta con `response`, p. ej. una
/// respuesta de ejemplo de `Responses/`, o con lo que decida `respond` para cada una. El cliente usa una
/// `URLSession` propia con un `URLProtocol` de prueba, así que corre igual en Linux y en el simulador, y
/// las pruebas en paralelo no se mezclan.
public final class RecordingAPI: @unchecked Sendable {
    public let client: GraphQLClient
    /// La dirección de GraphQL del cliente (`https://api.test/<id>/graphql`): la raíz de la API es su carpeta.
    public let endpoint: URL
    private let respond: @Sendable (RecordedRequest) -> RecordedResponse
    private let lock = NSLock()
    private var recorded: [RecordedRequest] = []

    /// - Parameter tokenProvider: el token de la sesión, si la prueba lo necesita; sin él las llamadas van
    ///   como públicas.
    public convenience init(
        responding response: Data,
        app: ClientApp = .amistad,
        appVersion: String = "1.2.3",
        tokenProvider: (any AccessTokenProviding)? = nil
    ) {
        self.init(app: app, appVersion: appVersion, tokenProvider: tokenProvider) { _ in response }
    }

    /// - Parameter respond: la respuesta a cada petición, ya guardada en `requests`. Corre en el hilo de la
    ///   red, que comparten todas las pruebas: no debe detenerse ahí.
    public convenience init(
        app: ClientApp = .amistad,
        appVersion: String = "1.2.3",
        tokenProvider: (any AccessTokenProviding)? = nil,
        respond: @escaping @Sendable (RecordedRequest) -> Data
    ) {
        self.init(app: app, appVersion: appVersion, tokenProvider: tokenProvider, respondHTTP: { (200, respond($0)) })
    }

    /// - Parameter respondHTTP: el estado HTTP y el cuerpo de cada respuesta (p. ej. un error con su estado),
    ///   como JSON.
    public convenience init(
        app: ClientApp = .amistad,
        appVersion: String = "1.2.3",
        tokenProvider: (any AccessTokenProviding)? = nil,
        respondHTTP: @escaping @Sendable (RecordedRequest) -> (status: Int, body: Data)
    ) {
        self.init(app: app, appVersion: appVersion, tokenProvider: tokenProvider, respondFile: {
            let (status, body) = respondHTTP($0)
            return RecordedResponse(status: status, body: body)
        })
    }

    /// - Parameters:
    ///   - respondFile: la respuesta completa a cada petición, con su tipo (p. ej. un archivo).
    ///   - gateObserver: lo que el cliente avisa de las compuertas de la API (`GraphQLClient`).
    public init(
        app: ClientApp = .amistad,
        appVersion: String = "1.2.3",
        tokenProvider: (any AccessTokenProviding)? = nil,
        gateObserver: (@Sendable (GateSignal) -> Void)? = nil,
        respondFile: @escaping @Sendable (RecordedRequest) -> RecordedResponse
    ) {
        self.respond = respondFile
        let id = UUID().uuidString
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        endpoint = URL(string: "https://api.test/\(id)/graphql")!
        client = GraphQLClient(
            configuration: APIConfiguration(
                endpoint: endpoint,
                app: app,
                appVersion: appVersion
            ),
            session: URLSession(configuration: configuration),
            tokenProvider: tokenProvider,
            gateObserver: gateObserver
        )
        RecordingURLProtocol.routes.add(self, id: id)
    }

    /// Lo que se pidió, en orden.
    public var requests: [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    fileprivate func answer(_ request: URLRequest) throws -> RecordedResponse {
        let recordedRequest = try RecordedRequest(request)
        lock.lock()
        recorded.append(recordedRequest)
        lock.unlock()
        return respond(recordedRequest)
    }
}

/// Una respuesta de prueba: el estado HTTP, el cuerpo y su tipo (`Content-Type`; sin él si es `nil`).
public struct RecordedResponse: Sendable {
    public var status: Int
    public var body: Data
    public var contentType: String?
    /// Otros encabezados de la respuesta (p. ej. `Retry-After`).
    public var headers: [String: String]

    public init(status: Int = 200, body: Data, contentType: String? = "application/json", headers: [String: String] = [:]) {
        self.status = status
        self.body = body
        self.contentType = contentType
        self.headers = headers
    }
}

/// Una petición a la API, ya leída: la operación, sus variables y los encabezados. Una petición que no es de
/// GraphQL (la bajada de un archivo) queda con la operación vacía.
public struct RecordedRequest: Sendable {
    /// `GET`, `POST`.
    public let method: String
    public let url: URL?
    public let operationName: String
    public let query: String
    public let variables: [String: JSONValue]
    /// Los encabezados como salieron.
    public let headers: [String: String]
    /// El cuerpo, byte por byte.
    public let body: Data
    /// Cuánto iba a esperar la respuesta (`URLRequest.timeoutInterval`).
    public let timeout: TimeInterval

    /// Un encabezado, sin importar mayúsculas.
    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    /// Los encabezados sin estos (sin importar mayúsculas).
    public func headers(without names: Set<String>) -> [String: String] {
        let excluded = Set(names.map { $0.lowercased() })
        return headers.filter { !excluded.contains($0.key.lowercased()) }
    }

    init(_ request: URLRequest) throws {
        method = request.httpMethod ?? "GET"
        url = request.url
        headers = request.allHTTPHeaderFields ?? [:]
        timeout = request.timeoutInterval
        body = Self.body(of: request)
        if method == "GET" {
            operationName = ""
            query = ""
            variables = [:]
            return
        }
        let decoded = try JSONDecoder().decode(Body.self, from: body)
        operationName = decoded.operationName
        query = decoded.query
        variables = decoded.variables
    }

    private struct Body: Decodable {
        let query: String
        let operationName: String
        let variables: [String: JSONValue]
    }

    /// `URLSession` entrega el cuerpo como flujo a un `URLProtocol`.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Contesta cada petición con el `RecordingAPI` que la hizo, según la dirección (una por instancia).
final class RecordingURLProtocol: URLProtocol {
    /// `URLSession` crea el protocolo por su clase, así que la ruta a cada `RecordingAPI` vive aquí.
    static let routes = Routes()

    final class Routes: @unchecked Sendable {
        private let lock = NSLock()
        private var apis: [String: WeakAPI] = [:]

        struct WeakAPI {
            weak var api: RecordingAPI?
        }

        func add(_ api: RecordingAPI, id: String) {
            lock.lock()
            apis[id] = WeakAPI(api: api)
            lock.unlock()
        }

        func api(for url: URL?) -> RecordingAPI? {
            guard let url, url.pathComponents.count > 1 else { return nil }
            lock.lock()
            defer { lock.unlock() }
            return apis[url.pathComponents[1]]?.api
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let api = Self.routes.api(for: request.url), let url = request.url else {
                throw URLError(.unsupportedURL)
            }
            let answer = try api.answer(request)
            let response = HTTPURLResponse(
                url: url,
                statusCode: answer.status,
                httpVersion: "HTTP/1.1",
                headerFields: answer.headers.merging(answer.contentType.map { ["Content-Type": $0] } ?? [:]) { _, type in type }
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: answer.body)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
