import AmistadCore
import Foundation
import Observation

/// Cobrar lo que le falta a un registro en puerta (permiso Taquilla): desde el registro (la búsqueda) o desde el
/// resultado «Falta pagar» del escáner.
///
/// Muestra a nombre de quién, el total, lo pagado y cuánto falta (de la lista); por omisión cobra todo el saldo. Un pago
/// parcial se ofrece («Cobrar solo una parte») si el registro tiene una fecha límite de pago por delante (o la lista no lo
/// dice); si la API contesta que se paga completo (`partial_not_allowed`), se explica y ya no se ofrece. Solo las formas
/// de pago que el evento acepta en puerta (`doorMethods`): efectivo, o terminal con su folio (obligatorio, único en el
/// evento).
///
/// Solo con red, y sin doble cobro, como la venta (`BoxOfficeViewModel`): el pago sale por `PendingCharges`, guardado
/// con su llave antes de mandarlo. Sin respuesta queda «No supimos si se cobró · Revisar» y, mientras no se confirme,
/// en este evento no se cobra ni se vende nada más (aunque se cierre la pantalla o se reinicie la app). Si el cobro sin
/// confirmar del evento es de otra pantalla, aquí también se ve y se revisa. Al cobrar, la lista guardada queda con lo
/// que contestó la API; si quedó pagado y venía de un escaneo, se regresa a marcar la entrada.
@MainActor
@Observable
public final class CollectPaymentViewModel: Identifiable {
    public let eventId: String
    public let registration: RosterRegistration
    /// «Cobrar solo una parte».
    public var partial = false
    /// El monto, en pesos, como se escribe («250», «1,250.50»).
    public var amountText: String
    public var method: PaymentMethod = .cash
    /// El folio de la terminal.
    public var reference = ""
    public private(set) var isSending = false
    /// El pago quedó registrado: cómo quedó el registro.
    public private(set) var recorded: PaymentRecorded?
    /// La API no lo aceptó: por qué.
    public private(set) var refusal: PaymentRefusal?
    public private(set) var problem: String?
    /// Se resolvió un cobro sin confirmar que no era un pago de este registro.
    public private(set) var notice: String?
    /// Una venta sin confirmar que se resolvió aquí: lo vendido, con sus boletos (hasta «Seguir»).
    public private(set) var resolvedSale: BoxOfficeSale?
    /// «Revisar» tampoco tuvo respuesta: se dice, con la hora del último intento.
    public private(set) var pendingProblem: String?
    /// Lo que la API (o la pantalla) no acepta, por dato: `amount`, `reference`. Lo que no está a la vista va arriba.
    public private(set) var fieldErrors: [String: String] = [:]
    /// La API dijo que este registro se paga completo.
    public private(set) var partialRefused = false
    /// Lo que falta por pagar ahora (de la lista, o de la última respuesta).
    public private(set) var balanceDueCents: Int
    /// Las formas de pago que el evento acepta en puerta (`doorMethods`), en el orden en que se ofrecen. Hasta saberlas,
    /// efectivo y terminal (la API decide: `method_not_allowed`).
    public private(set) var methods: [PaymentMethod] = [.cash, .terminal]
    /// Al revisar un cobro sin confirmar: cobró, y mi Taquilla ya no cubre ese registro (solo el cobro).
    public private(set) var limitedCharge = false

    private let generation: Int
    private let charges: PendingCharges
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let sessionDayId: String?
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - sessionDayId: el día de la función del registro, si se sabe (un permiso de ese día también alcanza).
    ///   - doorMethods: cómo saber las formas de pago que el evento acepta en puerta (`staffEvent.doorMethods`), al abrir;
    ///     `nil` si no se pudo.
    ///   - charges: los cobros sin confirmar (compartidos con las demás pantallas que cobran).
    public init(
        eventId: String,
        registration: RosterRegistration,
        sessionDayId: String? = nil,
        doorMethods: (@MainActor () async -> [PaymentMethod]?)? = nil,
        charges: PendingCharges,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        isOnline: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.eventId = eventId
        self.registration = registration
        self.sessionDayId = sessionDayId
        self.charges = charges
        self.session = session
        self.profile = profile
        self.isOnline = isOnline
        self.now = now
        generation = session.generation
        balanceDueCents = registration.amountDueCents
        amountText = Money.pesosText(registration.amountDueCents)
        loadDoorMethods = doorMethods
    }

    private let loadDoorMethods: (@MainActor () async -> [PaymentMethod]?)?

    // MARK: - Lo que se muestra

    public nonisolated var id: String { registration.id }

    public var title: String { registration.contactName.isEmpty ? "Sin nombre" : registration.contactName }

    /// «2 personas».
    public var people: String { StaffText.people(registration.attendees.filter(\.isActive).count) }

    /// Tengo Taquilla que alcanza este registro, en esta sesión.
    public var hasPermission: Bool {
        guard session.isSignedIn, session.generation == generation else { return false }
        return profile()?.event(eventId)?.canCollect(sessionId: registration.sessionId, sessionDayId: sessionDayId, at: now()) ?? false
    }

    /// Sin permiso, el aviso; `nil` con permiso.
    public var closedNotice: String? {
        guard !hasPermission else { return nil }
        return session.isSignedIn && profile()?.event(eventId)?.cancelled == true ? BoxOfficeText.eventCancelled : BoxOfficeText.noPermission
    }

    /// El cobro sin confirmar de este evento, si hay (de esta pantalla o de cualquier otra).
    public var pending: PendingCharges.State? {
        session.generation == generation ? charges.state(eventId: eventId) : nil
    }

    /// Se está mandando (o revisando) un cobro de este evento.
    public var isCharging: Bool { isSending || charges.isSending(eventId: eventId) }

    /// Se puede salir: siempre, menos con un cobro en camino (uno sin confirmar se queda guardado).
    public var canLeave: Bool { !isCharging }

    /// Se puede cambiar lo escrito y cobrar: no con un cobro en camino ni con uno sin confirmar en el evento.
    public var canEdit: Bool { !isCharging && pending == nil && recorded == nil && !limitedCharge }

    /// Se ofrece cobrar solo una parte: si el registro tiene una fecha límite de pago por delante (o la lista no lo dice),
    /// mientras la API no diga que se paga completo.
    public var offersPartial: Bool {
        guard !partialRefused, balanceDueCents > 1 else { return false }
        return registration.payBy.map { $0 > now() } ?? (registration.totalCents == nil)
    }

    /// «Total $500 · pagado $250», de la lista; `nil` si la lista no lo dice (una guardada antes del 9c).
    public var figures: String? {
        guard let total = registration.totalCents, let paid = registration.paidCents else { return nil }
        return "Total \(Fmt.money(total)) · pagado \(Fmt.money(paid))"
    }

    /// El evento no cobra en puerta: no se ofrece cobrar.
    public var noDoorMethods: Bool { methods.isEmpty }

    /// Lo que se cobraría: todo el saldo, o lo escrito. `nil` si lo escrito no es un monto.
    public var amountCents: Int? {
        partial ? Money.cents(fromPesos: amountText) : balanceDueCents
    }

    /// «Cobrar $250».
    public var chargeTitle: String {
        amountCents.map { "Cobrar \(Fmt.money($0))" } ?? "Cobrar"
    }

    /// La API dijo que ya no se le puede cobrar: cancelado, ya pagado o vencido sin lugar. Solo queda cerrar. Igual si el
    /// evento no cobra en puerta.
    public var cannotPay: Bool {
        switch refusal?.reason {
        case .notPayable?, .nothingDue?, .noRoom?: true
        default: noDoorMethods
        }
    }

    /// Quedó pagado: ya puede entrar.
    public var isPaid: Bool { recorded?.status == .confirmed }

    /// «Pagado», «Pago parcial», «Cancelado» si el registro se canceló después del cobro (también con `limited`), o
    /// «Cobrado» si mi Taquilla ya no cubre ese registro.
    public var resultTitle: String {
        if recorded?.status == .cancelled { return "Cancelado" }
        if limitedCharge || recorded?.limited == true { return "Cobrado" }
        return isPaid ? "Pagado" : "Pago parcial"
    }

    /// El resultado se muestra como bueno: pagado, o cobrado sin que se cancelara después.
    public var resultIsGood: Bool {
        guard recorded?.status != .cancelled else { return false }
        return isPaid || limitedCharge || recorded?.limited == true
    }

    /// Después de cobrar: «Pagado · total $700 · pagado $700» o «Quedan $300 por pagar» (o que se canceló después).
    public var summary: String? {
        if limitedCharge { return BoxOfficeText.limited }
        guard let recorded else { return nil }
        if recorded.limited {
            // Sin el registro: solo el cobro y su estado de hoy. Si se canceló después, también se dice.
            return recorded.status == .cancelled ? "\(BoxOfficeText.limited) \(BoxOfficeText.cancelledAfterward)" : BoxOfficeText.limited
        }
        let figures = "Total \(Fmt.money(recorded.totalCents)) · pagado \(Fmt.money(recorded.amountPaidCents))"
        switch recorded.status {
        case .confirmed:
            return "Pagado. \(figures)."
        case .cancelled:
            // El cobro sí quedó, y el registro se canceló después: no se dice «pagado».
            return BoxOfficeText.cancelledAfterward
        default:
            return "Quedan \(Fmt.money(recorded.balanceDueCents)) por pagar. \(figures)."
        }
    }

    // MARK: - Cobrar

    /// Al abrir: el cobro sin confirmar del evento, si hay.
    public func open() async {
        await charges.load(eventId: eventId)
        guard let loadDoorMethods, let accepted = await loadDoorMethods() else { return }
        methods = [PaymentMethod.cash, .terminal].filter(accepted.contains)
        if !methods.contains(method), let first = methods.first { method = first }
    }

    /// «Cobrar $250»: revisa el monto y el folio, lo guarda con una llave nueva y lo manda.
    public func pay() async {
        guard canEdit, hasPermission, !cannotPay, methods.contains(method) else { return }
        fieldErrors = [:]
        guard let amount = amountCents else {
            fieldErrors["amount"] = "Escribe un monto válido, como 250 o 250.50."
            return
        }
        guard amount > 0 else {
            fieldErrors["amount"] = "El monto debe ser mayor a cero."
            return
        }
        guard amount <= balanceDueCents else {
            fieldErrors["amount"] = "No puede pasar de lo que falta (\(Fmt.money(balanceDueCents)))."
            return
        }
        let reference = reference.trimmingCharacters(in: .whitespaces)
        if method == .terminal, reference.isEmpty {
            fieldErrors["reference"] = BoxOfficeText.referenceMissing
            return
        }
        guard isOnline() else {
            problem = BoxOfficeText.offline
            return
        }
        let request = PaymentRequest(
            eventId: eventId, registrationId: registration.id, amountCents: amount,
            payment: DoorPaymentInput(method: method, reference: method == .terminal ? reference : nil)
        )
        let names = registration.attendees.filter(\.isActive).map(\.name)
        let content = PendingCharge.Content.payment(request, names: names.isEmpty ? [registration.contactName] : names)
        notice = nil
        isSending = true
        defer { isSending = false }
        show(await charges.start(content, eventId: eventId), of: content)
    }

    /// «Revisar»: el cobro sin confirmar del evento, igual y con la misma llave.
    public func review() async {
        guard !isCharging, session.generation == generation, case .unconfirmed(let charge) = pending else { return }
        isSending = true
        defer { isSending = false }
        pendingProblem = nil
        let outcome = await charges.review(eventId: eventId)
        if case .unknown = outcome, case .unconfirmed(let still) = pending {
            pendingProblem = BoxOfficeText.noAnswerAgain(still.lastSentAt)
        }
        show(outcome, of: charge.content, reviewed: true)
    }

    /// «Volver a intentar» leer el cobro guardado que no se pudo leer.
    public func retryRead() async {
        await charges.load(eventId: eventId)
    }

    /// «Seguir» después de ver la venta que se resolvió aquí: de vuelta al cobro de este registro.
    public func closeResolvedSale() {
        resolvedSale = nil
    }

    /// «Descartar», ya confirmado: un cobro que no se puede confirmar, después de revisarlo en el panel.
    public func discardPending() async {
        guard !isCharging, case .cannotConfirm = pending else { return }
        await charges.discard(eventId: eventId)
    }

    /// Lo que contestó el servidor a un cobro (el de esta pantalla, o el sin confirmar que se revisó: `reviewed`, y entonces
    /// se dice que era ese intento).
    private func show(_ outcome: PendingCharges.Outcome, of content: PendingCharge.Content, reviewed: Bool = false) {
        guard session.generation == generation else { return }
        guard case .payment(let request, _) = content, request.registrationId == registration.id else {
            // Un cobro sin confirmar de otra pantalla (otro registro, o una venta): se dice cómo terminó, y una venta
            // muestra lo vendido.
            if let resolved = BoxOfficeText.resolved(outcome) {
                notice = resolved
                problem = nil
            }
            if case .sold(let sale) = outcome { resolvedSale = sale }
            return
        }
        switch outcome {
        case .sessionChanged:
            return
        case .unknown, .blocked, .cannotConfirm, .nothingPending, .unavailable:
            // Lo dice el cobro sin confirmar a la vista.
            problem = nil
        case .notSaved:
            problem = BoxOfficeText.notSaved
        case .recorded(let recorded):
            problem = nil
            self.recorded = recorded
            balanceDueCents = recorded.balanceDueCents
            refusal = nil
        case .charged:
            problem = nil
            limitedCharge = true
            refusal = nil
        case .notCharged:
            problem = BoxOfficeText.notCharged
        case .paymentRefused(let refusal):
            self.refusal = refusal
            switch refusal.reason {
            case .partialNotAllowed:
                partialRefused = true
                partial = false
            case .amountTooLarge:
                balanceDueCents = refusal.balanceDueCents
                amountText = Money.pesosText(refusal.balanceDueCents)
            case .notPayable, .nothingDue, .noRoom, .methodNotAllowed, .unknown:
                break
            }
            problem = reviewed ? BoxOfficeText.unconfirmedRefused(refusal) : BoxOfficeText.refusal(refusal)
        case .rejected(let error):
            if let rejected = error as? StaffRejected {
                // Junto a su dato si está a la vista (el folio con terminal, el monto al cobrar una parte); si no, arriba.
                var shown: [String: String] = [:]
                var hidden: [String] = []
                for (field, message) in rejected.fields {
                    if field == "input.reference", method == .terminal {
                        shown["reference"] = message
                    } else if field == "input.amount", partial {
                        shown["amount"] = message
                    } else {
                        hidden.append(message)
                    }
                }
                fieldErrors = shown
                problem = rejected.fields.isEmpty ? rejected.message : hidden.isEmpty ? nil : Sentences.join(hidden.sorted())
            } else {
                let appError = AppError(error)
                problem = appError.reason == .offline ? BoxOfficeText.offline : BoxOfficeText.notCharged(appError)
            }
        case .sold, .saleRefused:
            return
        }
    }
}
