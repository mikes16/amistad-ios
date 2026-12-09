import AmistadCore
import Foundation

/// Lo que se dice de las solicitudes de acceso en la pantalla del equipo.
enum TeamText {
    /// La solicitud ya no estaba pendiente: alguien más la decidió, se cerró al aprobar otra de la misma persona, o la
    /// respuesta de este mismo intento se perdió. Se vuelve a leer.
    static func notPending(_ status: StaffAccessRequest.Status) -> String {
        let what: String = switch status {
        case .approved: "ya se aprobó"
        case .rejected: "ya se rechazó"
        case .cancelled: "se canceló"
        default: "ya no está pendiente"
        }
        return "Esa solicitud \(what) (pudo decidirla otra persona). Ya se ve cómo quedó."
    }

    /// Un error al decidir que dice que ya no se puede: `not_found` (no es de un evento que coordino, o mi Coordinación
    /// terminó) o `permission_denied` (es mía). `nil` con cualquier otro.
    static func decisionFailure(_ error: AppError) -> String? {
        switch error.code {
        case "not_found": "Esa solicitud ya no es de un evento que coordinas (o tu Coordinación terminó)."
        case "permission_denied": "Esa solicitud es tuya: tus permisos los decide otra persona."
        default: nil
        }
    }

    /// Qué pidió: «Pide Entrada», «No dijo qué permiso».
    static func asked(_ permission: StaffPermission?) -> String {
        guard let permission, permission != .unknown else { return "No dijo qué permiso" }
        return "Pide \(permission.title)"
    }

    /// Sin cuenta no se le puede dar permiso.
    static let noAccount = "Ya no tiene cuenta: solo se puede rechazar."
}
