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
    /// Cuántos segundos pidió esperar el servidor antes de volver a intentar (`Retry-After`, con `rate_limited`).
    public let retryAfter: Int?
    /// El mensaje que escribió el panel (`localizedMessage`), con mantenimiento y con versión obligatoria.
    public let serverMessage: String?
    /// Con versión obligatoria: la página de la app en la tienda (`storeUrl`).
    public let storeURL: URL?

    public init(_ reason: Reason, code: String? = nil, retryAfter: Int? = nil, serverMessage: String? = nil, storeURL: URL? = nil) {
        self.reason = reason
        self.code = code
        self.retryAfter = retryAfter
        let trimmed = serverMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.serverMessage = trimmed?.isEmpty == false ? trimmed : nil
        self.storeURL = storeURL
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

    /// El texto que se le muestra a la persona. Con mantenimiento y versión obligatoria, el del panel si lo escribió.
    public var message: String {
        switch reason {
        case .offline:
            return "No hay conexión. Revisa tu internet e inténtalo de nuevo."
        case .unauthenticated:
            return "Tu sesión terminó. Inicia sesión de nuevo."
        case .sessionUnverified:
            return "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento."
        case .maintenance:
            return serverMessage ?? "Estamos haciendo ajustes. Vuelve en unos minutos."
        case .updateRequired:
            return serverMessage ?? "Actualiza la app para continuar."
        case .failed:
            return codeMessage ?? "No pudimos cargar esto. Inténtalo de nuevo."
        }
    }

    /// El texto de los códigos que se tratan igual en toda la app, o `nil` si el código no tiene uno propio. Una
    /// pantalla con texto propio para una falla lo usa antes de caer en el genérico.
    public var codeMessage: String? {
        switch code {
        case "rate_limited":
            return Self.rateLimitedMessage(retryAfter: retryAfter)
        case "feature_disabled":
            return "Esta función no está disponible por ahora."
        case "not_configured":
            return "Esto todavía no está listo. Inténtalo más tarde."
        default:
            return nil
        }
    }

    /// «Demasiados intentos», con cuánto esperar si el servidor lo dijo (`Retry-After`).
    public static func rateLimitedMessage(retryAfter: Int?) -> String {
        guard let seconds = retryAfter, seconds > 0 else {
            return "Demasiados intentos. Espera un momento."
        }
        if seconds < 60 {
            return "Demasiados intentos. Espera \(seconds) \(seconds == 1 ? "segundo" : "segundos") e inténtalo de nuevo."
        }
        let minutes = (seconds + 59) / 60
        return "Demasiados intentos. Espera \(minutes) \(minutes == 1 ? "minuto" : "minutos") e inténtalo de nuevo."
    }

    /// El título de una pantalla de error.
    public var title: String {
        switch reason {
        case .offline:
            return "Sin conexión"
        case .unauthenticated:
            return "Tu sesión terminó"
        case .sessionUnverified:
            return "No pudimos verificar tu sesión"
        case .maintenance:
            return "En mantenimiento"
        case .updateRequired:
            return "Actualiza la app"
        case .failed:
            switch code {
            case "rate_limited": return "Demasiados intentos"
            case "feature_disabled", "not_configured": return "No disponible"
            default: return "No se pudo cargar"
            }
        }
    }

    /// El icono (SF Symbols) de una pantalla de error. Sale del tipo de error: el de la red, solo sin conexión.
    public var symbol: String {
        switch reason {
        case .offline:
            return "wifi.exclamationmark"
        case .unauthenticated, .sessionUnverified:
            return "person.crop.circle.badge.exclamationmark"
        case .maintenance:
            return "wrench.and.screwdriver"
        case .updateRequired:
            return "arrow.down.app"
        case .failed:
            switch code {
            case "rate_limited": return "hourglass"
            case "feature_disabled", "not_configured": return "nosign"
            default: return "exclamationmark.triangle"
            }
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
