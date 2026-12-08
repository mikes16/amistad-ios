import AmistadCore
import Foundation

/// Lo que se dice en taquilla. Los avisos y los textos de error nunca llevan nombres, celulares ni folios: se pueden
/// leer en voz alta en la fila. Los datos de un cobro sin confirmar (a quiénes, cuánto, cuándo) van aparte, como datos
/// (`pendingDetails`), para revisarlo en el panel.
enum BoxOfficeText {
    /// Sin red no se cobra: cobrar mueve dinero y lugares.
    static let offline = "Taquilla necesita conexión: el precio y los lugares los revisa el servidor. Conéctate y vuelve a intentarlo. No se cobró nada."
    /// El último cobro salió y no hubo respuesta.
    static let unknown = "No supimos si se cobró. No cobres otra vez: toca «Revisar» para preguntarlo al servidor (no se cobra dos veces)."
    /// Hay un cobro sin confirmar en el evento (de esta pantalla o de otra, antes de reiniciar…).
    static let pending = "Hay un cobro sin confirmar en este evento. No cobres otra vez: toca «Revisar» para preguntarlo al servidor con la misma llave (no se cobra dos veces). Mientras tanto no se puede vender ni cobrar aquí."
    /// Ya no se puede preguntar al servidor por él.
    static let cannotConfirm = "No se pudo confirmar este cobro y el servidor ya no lo reconoce (pasaron casi 24 horas). Revísalo en el panel con estos datos; cuando lo hayas revisado, descártalo para volver a cobrar aquí."
    /// Un archivo de un cobro que esta versión no entiende.
    static let unreadable = "Hay un cobro sin confirmar que esta versión de la app no puede leer. Revisa en el panel los cobros de hoy de este evento; cuando lo hayas revisado, descártalo para volver a cobrar aquí."
    /// No se pudo escribir el cobro en el teléfono antes de mandarlo.
    static let notSaved = "No se pudo guardar el cobro en el teléfono antes de mandarlo (¿sin espacio?). No se cobró nada: libera espacio y vuelve a intentarlo."
    static let noPermission = "Ya no tienes el permiso de Taquilla en este evento."
    static let referenceMissing = "Escribe el folio de la terminal."

    /// Lo que se ve de un cobro sin confirmar, para revisarlo en el panel: qué fue, a quiénes, cuánto y cuándo.
    static func pendingDetails(_ charge: PendingCharge) -> [String] {
        let what: String = switch charge.content {
        case .sale(let request, _, _): "Venta en puerta · \(StaffText.people(request.people.count))"
        case .payment: "Cobro de lo que falta a un registro"
        }
        let names = charge.names.filter { !$0.isEmpty }
        var amount = "\(Fmt.money(charge.amountCents)) en \(method(charge.payment.method).lowercased())"
        if let reference = charge.payment.reference { amount += " · folio \(reference)" }
        return [what, names.isEmpty ? "Sin nombre" : names.joined(separator: ", "), amount, "Salió el \(StaffText.momentInSentence(charge.sentAt))"]
    }

    /// Se resolvió un cobro sin confirmar que no era el de esta pantalla.
    static func resolved(_ outcome: PendingCharges.Outcome) -> String? {
        switch outcome {
        case .sold: "La venta que estaba sin confirmar sí quedó registrada. Ya puedes cobrar aquí."
        case .recorded: "El cobro que estaba sin confirmar sí quedó registrado. Ya puedes cobrar aquí."
        case .saleRefused(let refusal): "La venta que estaba sin confirmar no se registró: \(Self.refusal(refusal)) Ya puedes cobrar aquí."
        case .paymentRefused(let refusal): "El cobro que estaba sin confirmar no se registró: \(Self.refusal(refusal)) Ya puedes cobrar aquí."
        case .rejected: "El cobro que estaba sin confirmar no se registró: el servidor no lo aceptó. Ya puedes cobrar aquí."
        default: nil
        }
    }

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

/// Un cobro en puerta que salió y falló: qué dice el error de lo que pasó con él.
enum ChargeError {
    enum Answer: Equatable {
        /// La API corrió la operación (o la rechazó por sus datos o permisos) y no cobró: también dice qué pasó con
        /// un envío anterior con la misma llave (si se hubiera hecho, la API contesta lo de entonces).
        case answered
        /// Se decidió antes de correr la operación (la sesión, la versión, el límite de peticiones, mantenimiento):
        /// no cobró, pero no dice nada de un envío anterior con la misma llave.
        case beforeRunning
        /// La llave ya se usó con otro contenido.
        case keyConflict
        /// No se sabe: sin red, sin respuesta a tiempo, una falla suya, una respuesta que no se entiende,
        /// `idempotency_in_progress`, la sesión sin comprobar (`auth_unavailable`).
        case noAnswer
    }

    private static let answered: Set<String> = ["permission_denied", "not_found", "forbidden", "validation_failed"]
    private static let beforeRunning: Set<String> = ["unauthenticated", "update_required", "rate_limited", "maintenance"]

    static func classify(_ error: any Error) -> Answer {
        if error is StaffRejected { return .answered }
        let error = AppError(error)
        switch error.reason {
        case .sessionUnverified, .offline: return .noAnswer
        case .unauthenticated, .maintenance, .updateRequired: return .beforeRunning
        case .failed: break
        }
        guard let code = error.code else { return .noAnswer }
        if answered.contains(code) { return .answered }
        if beforeRunning.contains(code) { return .beforeRunning }
        return code == "idempotency_conflict" ? .keyConflict : .noAnswer
    }
}
