import AmistadCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// El token para una llamada.
public enum AccessToken: Hashable, Sendable {
    /// Vigente: va en `Authorization: Bearer`.
    case bearer(String)
    /// Hay sesión, pero ahora no hay token (sin conexión, el servicio falló o tardó demasiado). La llamada
    /// va sin token; si la API pide sesión, falla con `sessionUnverified` y la sesión sigue.
    case unavailable
    /// No hay sesión: la llamada va como pública.
    case signedOut
}

/// Qué hacer con una llamada cuyo token rechazó la API (`unauthenticated`).
public enum TokenRejection: Hashable, Sendable {
    /// La sesión se renovó: la llamada se repite una vez, igual, con este token.
    case retry(with: String)
    /// La sesión ya no existe: la llamada falla con el `unauthenticated` de la API.
    case sessionEnded
    /// No se pudo confirmar la sesión: la llamada falla con `sessionUnverified` y la sesión sigue.
    case unverified
}

/// De dónde sale el token de la sesión. Lo implementa la sesión de la app.
public protocol AccessTokenProviding: Sendable {
    /// Se pide antes de cada llamada: debe ser vigente (quien lo da lo renueva si hace falta).
    func accessToken() async -> AccessToken
    /// La API contestó `unauthenticated` a una llamada que llevaba este token. Quien da el token decide:
    /// renovarlo para un solo reintento, dar la sesión por terminada o dejar la llamada como no verificada.
    /// Por omisión, la llamada falla con el error de la API.
    func tokenRejected(_ token: String) async -> TokenRejection
}

public extension AccessTokenProviding {
    func tokenRejected(_ token: String) async -> TokenRejection { .sessionEnded }
}

/// App que llama. Viaja en el encabezado `X-App` y decide configuración, versión mínima y funciones.
public enum ClientApp: String, Sendable, Codable {
    case amistad
    case servidores
}

public struct APIConfiguration: Sendable {
    /// Dirección de GraphQL, p. ej. `https://api.somosamistad.org/graphql`.
    public var endpoint: URL
    public var app: ClientApp
    /// Versión de la app, `MAJOR.MINOR.PATCH`.
    public var appVersion: String

    public init(endpoint: URL, app: ClientApp, appVersion: String) {
        self.endpoint = endpoint
        self.app = app
        self.appVersion = appVersion
    }
}

/// Cliente de la API de Amistad: una operación registrada, sus variables y la respuesta ya decodificada.
public final class GraphQLClient: @unchecked Sendable {
    public let configuration: APIConfiguration
    private let session: URLSession
    private let tokenProvider: AccessTokenProviding?
    private let gateObserver: (@Sendable (GateSignal) -> Void)?
    private let sequence = RequestSequence()

    /// - Parameter gateObserver: se entera de lo que dicen las compuertas de la API en cada respuesta: el error con
    ///   mantenimiento (`maintenance`) o con versión obligatoria (`update_required`), o que la respuesta pasó, con el
    ///   orden en que salió su petición. Sin respuesta (sin red) no se entera de nada. Se llama desde la tarea que hizo
    ///   la petición.
    public init(
        configuration: APIConfiguration,
        session: URLSession = .shared,
        tokenProvider: AccessTokenProviding? = nil,
        gateObserver: (@Sendable (GateSignal) -> Void)? = nil
    ) {
        self.configuration = configuration
        self.session = session
        self.tokenProvider = tokenProvider
        self.gateObserver = gateObserver
    }

    /// Ejecuta una operación.
    ///
    /// Si la API contesta `unauthenticated` a una llamada que llevó token, le pregunta a la sesión qué hacer
    /// (`tokenRejected`) y, si la sesión se renovó, repite la misma petición una sola vez con el token nuevo:
    /// el rechazo pasa antes de ejecutar, así que también es seguro en mutaciones (la `Idempotency-Key` se
    /// repite). Si el token renovado también se rechaza, o no se pudo renovar, falla con `sessionUnverified`.
    /// `auth_unavailable` (la API no pudo comprobar ningún token) no le pregunta nada a la sesión: falla como
    /// `sessionUnverified`, y quien llamó lo reintenta como cualquier fallo pasajero.
    ///
    /// - Parameters:
    ///   - idempotencyKey: obligatorio en las mutaciones que crean registros, pagos, entradas o ventas de taquilla.
    ///     Un reintento de la misma acción manda la misma llave.
    ///   - timeout: cuánto se espera la respuesta; sin él, lo de siempre de `URLRequest` (60 s). Para una operación
    ///     que puede tardar en el servidor (un lote de entradas espera su turno en el evento).
    public func perform<Response: Decodable>(
        _ operation: GraphQLOperation<Response>,
        variables: [String: JSONValue] = [:],
        idempotencyKey: UUID? = nil,
        timeout: TimeInterval? = nil
    ) async throws -> Response {
        try await withSession(
            makeRequest: {
                var request = try makeRequest(operation, variables: variables, idempotencyKey: idempotencyKey, token: $0)
                if let timeout { request.timeoutInterval = timeout }
                return request
            },
            send: { try await send($0, as: Response.self) }
        ).result
    }

    /// Como `perform`, y además el orden en que salió la petición: el mismo que lleva su `GateSignal`. Para quien
    /// compara lo que la respuesta dice con lo que avisaron las compuertas (la configuración de `ServiceStatus`).
    public func performOrdered<Response: Decodable>(
        _ operation: GraphQLOperation<Response>,
        variables: [String: JSONValue] = [:]
    ) async throws -> (response: Response, sent: UInt64) {
        let answer = try await withSession(
            makeRequest: { try makeRequest(operation, variables: variables, idempotencyKey: nil, token: $0) },
            send: { try await send($0, as: Response.self) }
        )
        return (answer.result, answer.sent)
    }

    /// Baja un archivo de la API (las rutas de `/files`, p. ej. el pase de Apple Wallet de un boleto) con el
    /// token de la sesión, los mismos encabezados de la app y el mismo trato a un token rechazado que
    /// `perform`. Los errores llegan con la misma forma que los de GraphQL.
    ///
    /// El archivo siempre se pide a la API (su servidor, bajo su raíz): el token solo sale hacia ella. Una ruta
    /// que no es de `files/` o que podría salirse (`..`, `//`, una dirección completa, `%2F`) no se pide: falla
    /// con `invalidPath`.
    ///
    /// - Parameter path: la ruta desde la raíz de la API, sin `/` al inicio, con cada tramo codificado con
    ///   `pathSegment(_:)` (`files/tickets/<id>/pass.pkpass`).
    public func file(at path: String) async throws -> APIFile {
        try await withSession(
            makeRequest: { try makeFileRequest(path: path, token: $0) },
            send: { try await sendFile($0) }
        ).result
    }

    /// Pide el token, arma la petición y la manda. Si la API contesta `unauthenticated` a una llamada que llevó
    /// token, le pregunta a la sesión qué hacer (`tokenRejected`) y, si la sesión se renovó, repite la misma
    /// petición una sola vez con el token nuevo.
    private func withSession<Result>(
        makeRequest: (AccessToken) throws -> URLRequest,
        send: (URLRequest) async throws -> Result
    ) async throws -> (result: Result, sent: UInt64) {
        let sent = sequence.next()
        do {
            let result = try await withToken(makeRequest: makeRequest, send: send)
            gateObserver?(GateSignal(error: nil, sent: sent))
            return (result, sent)
        } catch let error as APIError {
            if error.isMaintenance || error.isUpdateRequired {
                gateObserver?(GateSignal(error: error.appError, sent: sent))
            } else if case .server = error {
                // El servidor contestó la llamada: pasó las compuertas.
                gateObserver?(GateSignal(error: nil, sent: sent))
            }
            throw error
        }
    }

    private func withToken<Result>(
        makeRequest: (AccessToken) throws -> URLRequest,
        send: (URLRequest) async throws -> Result
    ) async throws -> Result {
        let token = await tokenProvider?.accessToken() ?? .signedOut
        var request = try makeRequest(token)
        do {
            return try await send(request)
        } catch let error as APIError where error.isUnauthenticated {
            switch token {
            case .signedOut:
                throw error
            case .unavailable:
                // Había sesión pero no token: la API no pudo saber quién llama. La sesión no se toca.
                throw APIError.sessionUnverified
            case .bearer(let rejected):
                switch await tokenProvider?.tokenRejected(rejected) ?? .sessionEnded {
                case .sessionEnded:
                    throw error
                case .unverified:
                    throw APIError.sessionUnverified
                case .retry(let renewed):
                    request.setValue("Bearer \(renewed)", forHTTPHeaderField: "Authorization")
                    do {
                        return try await send(request)
                    } catch let error as APIError where error.isUnauthenticated {
                        // Un solo reintento: el token recién renovado tampoco pasó. La sesión sigue.
                        throw APIError.sessionUnverified
                    }
                }
            }
        }
    }

    private func send<Response: Decodable>(_ request: URLRequest, as type: Response.Type) async throws -> Response {
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            throw APIError.transport(error)
        }
        let response = result.1 as? HTTPURLResponse
        return try Self.decode(
            Response.self,
            from: result.0,
            status: response?.statusCode ?? 200,
            retryAfter: response.flatMap { Self.retryAfter($0.value(forHTTPHeaderField: "Retry-After")) }
        )
    }

    private func sendFile(_ request: URLRequest) async throws -> APIFile {
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            throw APIError.transport(error)
        }
        let response = result.1 as? HTTPURLResponse
        let status = response?.statusCode ?? 200
        if (200..<300).contains(status) {
            return APIFile(data: result.0, contentType: response?.value(forHTTPHeaderField: "Content-Type"))
        }
        if let failure = try? JSONDecoder().decode(ErrorEnvelope.self, from: result.0), let errors = failure.errors, !errors.isEmpty {
            let retryAfter = Self.retryAfter(response?.value(forHTTPHeaderField: "Retry-After"))
            throw APIError.server(errors.map { $0.waiting(retryAfter) })
        }
        throw APIError.http(status: status)
    }

    /// Los segundos de `Retry-After`. Solo la forma en segundos: es la que manda la API.
    static func retryAfter(_ header: String?) -> Int? {
        guard let header, let seconds = Int(header.trimmingCharacters(in: .whitespaces)), seconds >= 0 else { return nil }
        return seconds
    }

    func makeFileRequest(path: String, token: AccessToken) throws -> URLRequest {
        // Solo `files/…`, y ningún tramo puede subir de carpeta ni empezar otra dirección. La ruta se resuelve
        // como relativa a la dirección de GraphQL: la petición (y el token) se quedan en el servidor de la API,
        // bajo su raíz (la carpeta de `graphql`).
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.first == "files", segments.allSatisfy({ Self.isSafeSegment(String($0)) }),
              let url = URL(string: path, relativeTo: Self.directoryBase(configuration.endpoint))?.absoluteURL else {
            throw APIError.invalidPath(path)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        setAppHeaders(on: &request, token: token)
        return request
    }

    /// La dirección de GraphQL sin «/» al final: así la carpeta de la API es la misma con y sin ella.
    static func directoryBase(_ endpoint: URL) -> URL {
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: true), parts.path.hasSuffix("/") else {
            return endpoint
        }
        parts.path.removeLast()
        return parts.url ?? endpoint
    }

    /// Un texto como un solo tramo de la ruta de un archivo (p. ej. el id de un boleto): todo lo que no es letra
    /// o número ASCII, `-`, `.`, `_` o `~` va como `%XX`, también `/`.
    public static func pathSegment(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    /// Letras y números ASCII, `-`, `.`, `_` y `~`: lo que va en una ruta sin codificar.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Un tramo seguro: solo caracteres sin reservar o `%XX`, y ya decodificado no está vacío, no es `.` ni `..`
    /// y no lleva `/` ni `\` (que un servidor podría leer como otra carpeta).
    static func isSafeSegment(_ segment: String) -> Bool {
        guard segment.unicodeScalars.allSatisfy({ unreserved.contains($0) || $0 == "%" }),
              let decoded = segment.removingPercentEncoding else { return false }
        return !decoded.isEmpty && decoded != "." && decoded != ".." && !decoded.contains("/") && !decoded.contains("\\")
    }

    func makeRequest<Response: Decodable>(
        _ operation: GraphQLOperation<Response>,
        variables: [String: JSONValue],
        idempotencyKey: UUID?,
        token: AccessToken
    ) throws -> URLRequest {
        var request = URLRequest(url: configuration.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        setAppHeaders(on: &request, token: token)
        if let idempotencyKey {
            request.setValue(idempotencyKey.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key")
        }
        let body = RequestBody(query: try operation.document(), operationName: operation.name, variables: variables)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// La app que llama, su versión y el token: lo que lleva toda petición a la API.
    private func setAppHeaders(on request: inout URLRequest, token: AccessToken) {
        request.setValue(configuration.app.rawValue, forHTTPHeaderField: "X-App")
        request.setValue("ios", forHTTPHeaderField: "X-Platform")
        request.setValue(configuration.appVersion, forHTTPHeaderField: "X-App-Version")
        if case .bearer(let token) = token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    static func decode<Response: Decodable>(
        _ type: Response.Type,
        from data: Data,
        status: Int,
        retryAfter: Int? = nil
    ) throws -> Response {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { try APIDate.decode($0) }

        // Los errores tienen la misma forma en GraphQL y en las respuestas HTTP previas a ejecutar.
        if let failure = try? decoder.decode(ErrorEnvelope.self, from: data), let errors = failure.errors, !errors.isEmpty {
            throw APIError.server(errors.map { $0.waiting(retryAfter) })
        }
        guard (200..<300).contains(status) else {
            throw APIError.http(status: status)
        }
        do {
            guard let value = try decoder.decode(DataEnvelope<Response>.self, from: data).data else {
                throw APIError.emptyResponse
            }
            return value
        } catch let error as DecodingError {
            throw APIError.decoding(String(describing: error))
        }
    }
}

private struct RequestBody: Encodable {
    let query: String
    let operationName: String
    let variables: [String: JSONValue]
}

private struct ErrorEnvelope: Decodable {
    let errors: [ServerError]?
}

private struct DataEnvelope<Response: Decodable>: Decodable {
    let data: Response?
}

/// Fechas de la API: `DateTime` es ISO 8601 en UTC, con o sin milisegundos.
enum APIDate {
    static func decode(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        if let date = parse(text) {
            return date
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Fecha no reconocida: \(text)")
    }

    static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

/// Un archivo que bajó la API: sus bytes y el tipo que dijo (`Content-Type`).
public struct APIFile: Sendable {
    public let data: Data
    public let contentType: String?

    public init(data: Data, contentType: String?) {
        self.data = data
        self.contentType = contentType
    }
}

private extension ServerError {
    /// El mismo error con el `Retry-After` de su respuesta.
    func waiting(_ seconds: Int?) -> ServerError {
        var copy = self
        copy.retryAfter = seconds
        return copy
    }
}

/// El orden en que salen las peticiones de un cliente: uno más cada vez, sin repetirse entre tareas.
private final class RequestSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var last: UInt64 = 0

    func next() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        last += 1
        return last
    }
}
