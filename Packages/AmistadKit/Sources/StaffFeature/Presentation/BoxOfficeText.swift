import AmistadCore
import Foundation

/// Lo que se dice en taquilla. Nunca lleva nombres, celulares ni folios: los textos de error se pueden leer en voz alta
/// en la fila.
enum BoxOfficeText {
    /// Sin red no se cobra: cobrar mueve dinero y lugares.
    static let offline = "Taquilla necesita conexión: el precio y los lugares los revisa el servidor. Conéctate y vuelve a intentarlo. No se cobró nada."
    /// El último cobro salió y no hubo respuesta.
    static let unknown = "No supimos si se cobró. No cobres otra vez: toca «Revisar» para preguntarlo al servidor (no se cobra dos veces)."
    static let noPermission = "Ya no tienes el permiso de Taquilla en este evento."
    /// Se perdió el permiso con un cobro sin respuesta.
    static let noPermissionWithUnknown = "Ya no tienes el permiso de Taquilla en este evento. Hubo un cobro sin respuesta: pide a Coordinación que revise en Totales si quedó registrado antes de cobrar otra vez."
    static let referenceMissing = "Escribe el folio de la terminal."

    /// «Cobrar $700», «Registrar sin costo».
    static func chargeButton(_ cents: Int) -> String {
        cents > 0 ? "Cobrar \(Fmt.money(cents))" : "Registrar sin costo"
    }

    /// «Efectivo», «Terminal».
    static func method(_ method: PaymentMethod) -> String {
        switch method {
        case .cash: "Efectivo"
        case .terminal: "Terminal"
        case .card: "Tarjeta en línea"
        case .unknown: "Otra forma"
        }
    }

    /// Por qué no se vende, con qué hacer.
    static func refusal(_ refusal: BoxOfficeRefusal) -> String {
        switch refusal {
        case .alreadyRegistered:
            "Alguien de este grupo ya tiene lugar en este evento. Búscalo en la lista: si le falta pagar, cóbrale desde su registro."
        case .eventFull:
            "Ya no hay lugares para tantas personas."
        case .notOpen(let message):
            message
        case .partyTooLarge(let max):
            "Se pueden registrar hasta \(max) personas a la vez. Divide el grupo en dos ventas."
        case .paymentMethodNotAllowed(let allowed, _):
            allowed.contains(.cash) || allowed.contains(.terminal)
                ? "Este evento acepta en puerta: \(allowed.filter { $0 == .cash || $0 == .terminal }.map { method($0).lowercased() }.joined(separator: " o "))."
                : "Este evento no acepta pago en puerta."
        case .priceChanged(let newTotal):
            "El precio cambió: ahora el total es \(Fmt.money(newTotal)). Revísalo antes de cobrar."
        }
    }

    /// Por qué no se aceptó un pago.
    static func refusal(_ refusal: PaymentRefusal) -> String {
        switch refusal.reason {
        case .notPayable: "Este registro ya no recibe pagos: está cancelado o cerrado."
        case .nothingDue: "Este registro ya está pagado."
        case .amountTooLarge: "El monto pasa de lo que falta por pagar (\(Fmt.money(refusal.balanceDueCents)))."
        case .partialNotAllowed: "Este registro se paga completo: no tiene una fecha límite de pago por delante, así que no acepta pagos parciales."
        case .noRoom: "Este registro venció y ya no hay lugar para reactivarlo."
        case .unknown: refusal.message
        }
    }
}

/// Un cobro en puerta que salió: si un error dice que la API no cobró (contestó algo) o si no se sabe.
enum ChargeError {
    /// Respuestas de la API que dicen que no hizo nada: la llave ya no se repite y se puede corregir lo que se mandó.
    private static let answered: Set<String> = [
        "permission_denied", "not_found", "forbidden", "validation_failed", "unauthenticated", "update_required",
        "rate_limited", "idempotency_conflict",
    ]

    /// La API contestó y no cobró. Lo demás (sin red, sin respuesta a tiempo, una falla suya, una respuesta que no se
    /// entiende, `idempotency_in_progress`) no se sabe: se pregunta otra vez con la misma llave.
    static func isAnswer(_ error: any Error) -> Bool {
        if error is StaffRejected { return true }
        let error = AppError(error)
        guard let code = error.code else { return false }
        return answered.contains(code) && error.reason != .sessionUnverified
    }
}
