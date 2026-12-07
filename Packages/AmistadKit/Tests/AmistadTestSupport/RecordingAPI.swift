import AmistadAPI
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Un `GraphQLClient` que no sale a la red, para probar los repositorios reales.
///
/// Guarda cada petición tal como saldría (encabezados y cuerpo) y la contesta con `response`, p. ej. una
/// respuesta de ejemplo de `Responses/`. El cliente usa una `URLSession` propia con un `URLProtocol` de
/// prueba, así que corre igual en Linux y en el simulador, y las pruebas en paralelo no se mezclan.
public final class RecordingAPI: @unchecked Sendable {
    public let client: GraphQLClient
    private let response: Data
    private let lock = NSLock()
    private var recorded: [RecordedRequest] = []

    /// - Parameter tokenProvider: el token de la sesión, si la prueba lo necesita; sin él las llamadas van
    ///   como públicas.
    public init(
        responding response: Data,
        app: ClientApp = .amistad,
        appVersion: String = "1.2.3",
        tokenProvider: (any AccessTokenProviding)? = nil
    ) {
        self.response = response
        let id = UUID().uuidString
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordingURLProtocol.self]
        client = GraphQLClient(
            configuration: APIConfiguration(
                endpoint: URL(string: "https://api.test/\(id)/graphql")!,
                app: app,
                appVersion: appVersion
            ),
            session: URLSession(configuration: configuration),
            tokenProvider: tokenProvider
        )
        RecordingURLProtocol.routes.add(self, id: id)
    }

    /// Lo que se pidió, en orden.
    public var requests: [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    fileprivate func answer(_ request: URLRequest) throws -> Data {
        let recordedRequest = try RecordedRequest(request)
        lock.lock()
        recorded.append(recordedRequest)
        lock.unlock()
        return response
    }
}

/// Una petición a la API, ya leída: la operación, sus variables y los encabezados.
public struct RecordedRequest: Sendable {
    public let operationName: String
    public let query: String
    public let variables: [String: JSONValue]
    private let headers: [String: String]

    /// Un encabezado, sin importar mayúsculas.
    public func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }

    init(_ request: URLRequest) throws {
        headers = request.allHTTPHeaderFields ?? [:]
        let body = try JSONDecoder().decode(Body.self, from: Self.body(of: request))
        operationName = body.operationName
        query = body.query
        variables = body.variables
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
            let data = try api.answer(request)
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
