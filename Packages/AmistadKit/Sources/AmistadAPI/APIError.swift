import AmistadCore
import Foundation

/// Un error como lo manda la API, tanto en `errors` de GraphQL como en las respuestas HTTP previas a ejecutar.
public struct ServerError: Decodable, Hashable, Sendable {
    /// Texto para registro. La app decide por `code`, nunca por el mensaje.
    public let message: String
    /// Código estable: `unauthenticated`, `maintenance`, `update_required`, `not_found`…
    public let code: String?
    /// Id de la petición, para buscarla en los registros del servidor.
    public let requestId: String?
    /// Con `validation_failed`: qué dato está mal y por qué (`extensions.fields`), en el orden de la API. El campo es
    /// la ruta del argumento como lo escribió la app (`input.name`, `personId`); el mensaje es para mostrar junto a
    /// ese dato.
    public let fields: [FieldError]
    /// Con mantenimiento y versión obligatoria: el mensaje que escribió el panel (`extensions.localizedMessage`).
    public let localizedMessage: LocalizedText?
    /// Con versión obligatoria: la página de la app en la tienda (`extensions.storeUrl`).
    public let storeUrl: String?
    /// Cuántos segundos pidió esperar el servidor (encabezado `Retry-After` de la respuesta, con `rate_limited`).
    public internal(set) var retryAfter: Int?

    /// Un dato que la API no aceptó.
    public struct FieldError: Decodable, Hashable, Sendable {
        public let field: String
        public let message: String

        public init(field: String, message: String) {
            self.field = field
            self.message = message
        }
    }

    private enum CodingKeys: String, CodingKey {
        case message, extensions
    }

    private enum ExtensionKeys: String, CodingKey {
        case code, requestId, fields, localizedMessage, storeUrl
    }

    public init(
        message: String,
        code: String?,
        requestId: String? = nil,
        fields: [FieldError] = [],
        localizedMessage: LocalizedText? = nil,
        storeUrl: String? = nil,
        retryAfter: Int? = nil
    ) {
        self.message = message
        self.code = code
        self.requestId = requestId
        self.fields = fields
        self.localizedMessage = localizedMessage
        self.storeUrl = storeUrl
        self.retryAfter = retryAfter
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = (try? container.decode(String.self, forKey: .message)) ?? ""
        if let extensions = try? container.nestedContainer(keyedBy: ExtensionKeys.self, forKey: .extensions) {
            code = try? extensions.decode(String.self, forKey: .code)
            requestId = try? extensions.decode(String.self, forKey: .requestId)
            // Uno que no se entienda no tumba el error: sin campos, la pantalla muestra el error general.
            fields = (try? extensions.decode([LossyFieldError].self, forKey: .fields))?.compactMap(\.value) ?? []
            localizedMessage = (try? extensions.decode(WireText.self, forKey: .localizedMessage))?.text
            storeUrl = try? extensions.decode(String.self, forKey: .storeUrl)
        } else {
            code = nil
            requestId = nil
            fields = []
            localizedMessage = nil
            storeUrl = nil
        }
        retryAfter = nil
    }

    /// Un texto en dos idiomas como lo manda el error: cualquiera de los dos puede faltar.
    private struct WireText: Decodable {
        let es: String?
        let en: String?

        var text: LocalizedText? {
            let es = es ?? ""
            guard !es.isEmpty || en?.isEmpty == false else { return nil }
            return LocalizedText(es: es, en: en)
        }
    }

    /// Un renglón de `fields` que puede venir incompleto: se ignora en lugar de tumbar los demás.
    private struct LossyFieldError: Decodable {
        let value: FieldError?

        init(from decoder: Decoder) throws {
            value = try? FieldError(from: decoder)
        }
    }
}

public enum APIError: Error, Sendable {
    /// Falta el archivo `.graphql` de la operación en el módulo.
    case missingDocument(String)
    /// No hubo conexión o se cortó.
    case transport(URLError)
    /// El servidor contestó con un estado HTTP de error y sin cuerpo que se entienda.
    case http(status: Int)
    /// El servidor contestó con errores.
    case server([ServerError])
    /// La respuesta llegó sin `data`.
    case emptyResponse
    /// La respuesta no tiene la forma que la app espera.
    case decoding(String)
    /// La API pidió sesión y no se pudo confirmar la que hay: rechazó también el token renovado, no se pudo
    /// renovar, o la llamada salió sin token porque no lo hubo a tiempo. La sesión sigue abierta.
    case sessionUnverified
    /// La ruta de un archivo no es de la API (podría salirse de su raíz): no se pidió.
    case invalidPath(String)
}

public extension APIError {
    /// Código del primer error del servidor.
    var code: String? {
        if case .server(let errors) = self {
            return errors.compactMap(\.code).first
        }
        return nil
    }

    /// Con `validation_failed`, el mensaje de cada dato que la API no aceptó, por la ruta del argumento
    /// (`input.name`): el primero de cada dato, si trae varios. Vacío con cualquier otro error.
    var fieldMessages: [String: String] {
        guard case .server(let errors) = self else { return [:] }
        var messages: [String: String] = [:]
        for error in errors where error.code == "validation_failed" {
            for field in error.fields where messages[field.field] == nil {
                messages[field.field] = field.message
            }
        }
        return messages
    }

    /// La sesión venció o la operación pide iniciar sesión.
    var isUnauthenticated: Bool { code == "unauthenticated" }

    /// La API no pudo comprobar el token porque el servicio de inicio de sesión no le dio sus llaves (HTTP 503 con
    /// `Retry-After`). No dice nada de la sesión: es un fallo pasajero del servidor, como si no hubiera contestado.
    /// Nunca cierra la sesión ni pide renovar el token.
    var isAuthUnavailable: Bool { code == "auth_unavailable" }

    /// La API está en mantenimiento.
    var isMaintenance: Bool { code == "maintenance" }

    /// Esta versión de la app ya no se acepta: hay que actualizar.
    var isUpdateRequired: Bool { code == "update_required" }

    /// El primer error del servidor, si contestó con errores.
    var firstServerError: ServerError? {
        if case .server(let errors) = self { return errors.first(where: { $0.code != nil }) ?? errors.first }
        return nil
    }

    /// Sin conexión: vale la pena reintentar.
    var isOffline: Bool {
        if case .transport = self { return true }
        return false
    }
}

extension APIError: AppErrorConvertible {
    /// Lo que el error significa para la app. Se decide por `code`, nunca por el mensaje.
    public var appError: AppError {
        switch self {
        case .transport:
            return AppError(.offline)
        case .server where isUnauthenticated:
            return AppError(.unauthenticated, code: code)
        case .server where isAuthUnavailable:
            // No se pudo verificar la sesión, y la sesión sigue: lo mismo que un token que no se pudo confirmar.
            return AppError(.sessionUnverified, code: code)
        case .server where isMaintenance:
            return AppError(.maintenance, code: code, serverMessage: firstServerError?.localizedMessage?.localized)
        case .server where isUpdateRequired:
            let server = firstServerError
            return AppError(
                .updateRequired,
                code: code,
                serverMessage: server?.localizedMessage?.localized,
                storeURL: server?.storeUrl.flatMap(AppUpdate.storeLink)
            )
        case .server:
            return AppError(.failed, code: code, retryAfter: firstServerError?.retryAfter)
        case .sessionUnverified:
            return AppError(.sessionUnverified, code: "unauthenticated")
        case .missingDocument, .http, .emptyResponse, .decoding, .invalidPath:
            return AppError(.failed)
        }
    }
}

extension APIError: LocalizedError {
    public var errorDescription: String? {
        appError.message
    }
}
