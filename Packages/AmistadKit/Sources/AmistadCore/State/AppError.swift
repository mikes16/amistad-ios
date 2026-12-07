import Foundation

/// Un error como lo ve la app: por qué falló y qué texto se le muestra a la persona.
///
/// La app decide por `reason`, que sale del `code` de la API, nunca por el mensaje. La capa de datos
/// no necesita traducir nada a mano: `APIError` sabe convertirse (`AppErrorConvertible`) y
/// `AppError(error)` lo hace con cualquier error.
public struct AppError: Error, Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        /// No hubo conexión o se cortó: vale la pena reintentar.
        case offline
        /// La sesión venció o la operación pide iniciar sesión (`unauthenticated`).
        case unauthenticated
        /// Hay sesión, pero la API no aceptó su token y no se pudo confirmar con uno renovado (o no había
        /// token en ese momento). La sesión sigue abierta: vale la pena reintentar en un momento.
        case sessionUnverified
        /// La API está en mantenimiento (`maintenance`).
        case maintenance
        /// Esta versión de la app ya no se acepta: hay que actualizar (`update_required`).
        case updateRequired
        /// Cualquier otra falla: el servidor falló, la respuesta no se entendió u otro código de la API.
        case failed
    }

    public let reason: Reason
    /// El `code` que mandó la API, si mandó uno (`not_found`, `forbidden`…).
    public let code: String?

    public init(_ reason: Reason, code: String? = nil) {
        self.reason = reason
        self.code = code
    }

    /// Convierte cualquier error. Lo que no se reconoce cuenta como `.failed`.
    public init(_ error: any Error) {
        if let error = error as? AppError {
            self = error
        } else if let error = error as? any AppErrorConvertible {
            self = error.appError
        } else if error is URLError {
            self.init(.offline)
        } else {
            self.init(.failed)
        }
    }

    /// El texto que se le muestra a la persona.
    public var message: String {
        switch reason {
        case .offline:
            return "No hay conexión. Revisa tu internet e inténtalo de nuevo."
        case .unauthenticated:
            return "Tu sesión terminó. Inicia sesión de nuevo."
        case .sessionUnverified:
            return "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento."
        case .maintenance:
            return "Estamos haciendo ajustes. Vuelve en unos minutos."
        case .updateRequired:
            return "Actualiza la app para continuar."
        case .failed:
            return "No pudimos cargar esto. Inténtalo de nuevo."
        }
    }
}

extension AppError: LocalizedError {
    public var errorDescription: String? { message }
}

/// Un error que sabe decir qué significa para la app. Lo implementa `APIError` en `AmistadAPI`.
public protocol AppErrorConvertible: Error {
    var appError: AppError { get }
}
