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
    static let cannotConfirm = "No se pudo confirmar este cobro y ya no se puede volver a preguntar con su llave (pasaron más de 6 horas, el reloj del teléfono no es confiable o el servidor no la reconoce). Revísalo en el panel con estos datos; cuando lo hayas revisado, descártalo para volver a cobrar aquí."

    /// «Revisar» tampoco tuvo respuesta.
    static func noAnswerAgain(_ lastSentAt: Date) -> String {
        "Tampoco hubo respuesta esta vez (último intento: \(StaffText.momentInSentence(lastSentAt))). No cobres otra vez: revisa la señal y vuelve a tocar «Revisar»."
    }
    /// Un archivo de un cobro que esta versión no entiende.
    static let unreadable = "Hay un cobro sin confirmar que esta versión de la app no puede leer. Revisa en el panel los cobros de hoy de este evento; cuando lo hayas revisado, descártalo para volver a cobrar aquí."
    /// Hay un cobro guardado que no se pudo leer ahora.
    static let unavailable = "Hay un cobro guardado de este evento que no se pudo leer (¿el teléfono se acaba de reiniciar y sigue bloqueado?). No se sabe si está sin confirmar: mientras no se lea, aquí no se cobra. Toca «Volver a intentar»."
    /// El servidor no cobró (contestó con un error o lo rechazó antes de correr la operación).
    static func notCharged(_ error: AppError) -> String {
        Sentences.join(StaffText.failure(error, doing: "cobrar"), "No se cobró nada.")
    }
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
        var lines = [what, names.isEmpty ? "Sin nombre" : names.joined(separator: ", "), amount, "Salió el \(StaffText.momentInSentence(charge.sentAt))"]
        if charge.attempts > 1 {
            lines.append("\(charge.attempts) intentos; el último, el \(StaffText.momentInSentence(charge.lastSentAt))")
        }
        return lines
    }

    /// Se resolvió un cobro sin confirmar que no era el de esta pantalla.
    static func resolved(_ outcome: PendingCharges.Outcome) -> String? {
        switch outcome {
        case .sold: "La venta que estaba sin confirmar sí quedó registrada. Ya puedes cobrar aquí."
        case .recorded(let recorded) where recorded.status == .cancelled:
            "El cobro que estaba sin confirmar sí quedó registrado, pero después se canceló el registro: \(refundedAfterward) Ya puedes cobrar aquí."
        case .recorded: "El cobro que estaba sin confirmar sí quedó registrado. Ya puedes cobrar aquí."
        case .saleRefused(let refusal): "La venta que estaba sin confirmar no se registró: \(Self.refusal(refusal)) Ya puedes cobrar aquí."
        case .paymentRefused(let refusal): "\(unconfirmedRefused(refusal)) Ya puedes cobrar aquí."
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

    /// Un cobro que sí quedó registrado y cuyo registro se canceló después (lo dice `registrationStatus`).
    static let refundedAfterward = "ese dinero se devuelve."

    /// Un cobro que estaba sin confirmar no se registró: por qué. Si ya no se le puede cobrar (`not_payable`), lo que se
    /// haya recibido por ese intento se devuelve.
    static func unconfirmedRefused(_ refusal: PaymentRefusal) -> String {
        let text = "El cobro que estaba sin confirmar no se registró: \(Self.refusal(refusal))"
        return refusal.reason == .notPayable ? "\(text) Si recibiste ese dinero, devuélvelo." : text
    }

    /// Por qué no se aceptó un pago. `not_payable` con saldo 0: se canceló (el registro, o su función o su evento) y no
    /// debe nada. Con saldo (la API también lo contesta para un registro en lista de espera) no se dice por qué.
    static func refusal(_ refusal: PaymentRefusal) -> String {
        switch refusal.reason {
        case .notPayable: refusal.balanceDueCents == 0 ? "Se canceló; no debe nada." : "Este registro no recibe pagos."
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
    /// Lo que la API decide antes de correr la operación, en su orden (`HttpPipelineModule`, `GraphqlRequestMiddleware`
    /// y los guardias): mantenimiento y versión, el token (`auth_unavailable` sale de aquí, pero ese se queda como sin
    /// respuesta), el límite por IP, el límite por cuenta, la operación que no está registrada (`unknown_operation`) o que
    /// no es válida (`invalid_operation`: no se entiende, pasa de tamaño o de profundidad), la cuenta que pide la
    /// operación. `feature_disabled` y `not_configured` cuentan como «antes de correr» porque hoy ninguna mutación de cobro
    /// puede lanzarlos después de guardar: es una suposición sobre el backend, ya pedida a la API como regla.
    private static let beforeRunning: Set<String> = [
        "unauthenticated", "update_required", "rate_limited", "maintenance",
        "unknown_operation", "invalid_operation", "feature_disabled", "not_configured",
    ]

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

/// Lo que se dice fuera de la taquilla de los cobros sin confirmar.
public enum ChargeText {
    /// Antes de salir de la cuenta (y en «Mi cuenta»): cuántos eventos tienen un cobro sin confirmar. `nil` si ninguno.
    public static func unconfirmedBeforeSignOut(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        let what = count == 1 ? "Tienes un cobro en puerta sin confirmar" : "Tienes cobros en puerta sin confirmar en \(count) eventos"
        return "\(what). No se borra: revísalo en la pantalla del evento cuando vuelvas a entrar con esta cuenta."
    }

    /// En «Mi cuenta»: el botón que lleva al evento con un cobro sin confirmar.
    public static func review(eventTitle: String?) -> String {
        guard let eventTitle, !eventTitle.isEmpty else { return "Revisar el cobro sin confirmar" }
        return "Revisar el cobro sin confirmar · \(eventTitle)"
    }
}
