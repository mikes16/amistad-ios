import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// De dónde sale el token de la sesión. Sin sesión devuelve `nil` y la llamada va como pública.
public protocol AccessTokenProviding: Sendable {
    /// Se pide antes de cada llamada: debe ser vigente (quien lo da lo renueva si hace falta).
    func accessToken() async -> String?
    /// La API contestó `unauthenticated` a una llamada que llevaba este token. El cliente no reintenta:
    /// quien da el token decide qué hacer (la app cierra la sesión). Por omisión no hace nada.
    func tokenRejected(_ token: String) async
}

public extension AccessTokenProviding {
    func tokenRejected(_ token: String) async {}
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

    public init(
        configuration: APIConfiguration,
        session: URLSession = .shared,
        tokenProvider: AccessTokenProviding? = nil
    ) {
        self.configuration = configuration
        self.session = session
        self.tokenProvider = tokenProvider
    }

    /// Ejecuta una operación.
    /// - Parameter idempotencyKey: obligatorio en las mutaciones que crean registros, pagos, entradas o ventas
    ///   de taquilla. Un reintento de la misma acción manda la misma llave.
    public func perform<Response: Decodable>(
        _ operation: GraphQLOperation<Response>,
        variables: [String: JSONValue] = [:],
        idempotencyKey: UUID? = nil
    ) async throws -> Response {
        let request = try await makeRequest(operation, variables: variables, idempotencyKey: idempotencyKey)

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            throw APIError.transport(error)
        }

        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 200
        do {
            return try Self.decode(Response.self, from: result.0, status: status)
        } catch let error as APIError where error.isUnauthenticated {
            // Se avisa una vez por llamada y el error sigue su camino: sin reintento, no hay ciclo.
            if let token = Self.bearer(of: request) {
                await tokenProvider?.tokenRejected(token)
            }
            throw error
        }
    }

    /// El token que llevó una petición, si llevó uno.
    static func bearer(of request: URLRequest) -> String? {
        guard let value = request.value(forHTTPHeaderField: "Authorization"), value.hasPrefix("Bearer ") else {
            return nil
        }
        return String(value.dropFirst("Bearer ".count))
    }

    func makeRequest<Response: Decodable>(
        _ operation: GraphQLOperation<Response>,
        variables: [String: JSONValue],
        idempotencyKey: UUID?
    ) async throws -> URLRequest {
        var request = URLRequest(url: configuration.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.app.rawValue, forHTTPHeaderField: "X-App")
        request.setValue("ios", forHTTPHeaderField: "X-Platform")
        request.setValue(configuration.appVersion, forHTTPHeaderField: "X-App-Version")
        if let token = await tokenProvider?.accessToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let idempotencyKey {
            request.setValue(idempotencyKey.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key")
        }
        let body = RequestBody(query: try operation.document(), operationName: operation.name, variables: variables)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    static func decode<Response: Decodable>(_ type: Response.Type, from data: Data, status: Int) throws -> Response {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { try APIDate.decode($0) }

        // Los errores tienen la misma forma en GraphQL y en las respuestas HTTP previas a ejecutar.
        if let failure = try? decoder.decode(ErrorEnvelope.self, from: data), let errors = failure.errors, !errors.isEmpty {
            throw APIError.server(errors)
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
