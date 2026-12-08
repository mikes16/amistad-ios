import AmistadCore
import Foundation
import Observation

/// Cobrar lo que le falta a un registro en puerta (permiso Taquilla): desde el registro (la búsqueda) o desde el
/// resultado «Falta pagar» del escáner.
///
/// Muestra a nombre de quién y cuánto falta; por omisión cobra todo el saldo. Un pago parcial se puede intentar
/// («Cobrar solo una parte»): la API lo acepta solo si el registro tiene una fecha límite de pago por delante, y si no
/// (`partial_not_allowed`) se explica y ya no se ofrece. La lista no dice el total ni lo pagado: se dicen con la
/// respuesta. Efectivo, o terminal con su folio (que no se puede repetir).
///
/// Solo con red, y sin doble cobro, como la venta (`BoxOfficeViewModel`): la llave se repite mientras no haya
/// respuesta; sin respuesta queda «No supimos si se cobró · Revisar» y no se puede cambiar nada. Al cobrar, la lista
/// guardada queda con lo que contestó la API; si quedó pagado y venía de un escaneo, se regresa a marcar la entrada.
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
    /// Lo que la API (o la pantalla) no acepta, por dato: `amount`, `reference`.
    public private(set) var fieldErrors: [String: String] = [:]
    public private(set) var unknownOutcome = false
    /// La API dijo que este registro se paga completo.
    public private(set) var partialRefused = false
    /// Lo que falta por pagar ahora (de la lista, o de la última respuesta).
    public private(set) var balanceDueCents: Int

    private struct PaymentAttempt: Equatable {
        let request: PaymentRequest
    }

    private var keys: RetryKey<PaymentAttempt>
    private var lastAttempt: PaymentAttempt?
    private let generation: Int
    private let repository: any BoxOfficeRepository
    private let rosters: OfflineRosters
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let sessionDayId: String?
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - sessionDayId: el día de la función del registro, si se sabe (un permiso de ese día también alcanza).
    ///   - makeKey: la llave de cada cobro; las pruebas la fijan.
    public init(
        eventId: String,
        registration: RosterRegistration,
        sessionDayId: String? = nil,
        repository: any BoxOfficeRepository,
        rosters: OfflineRosters,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        isOnline: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() },
        makeKey: @escaping () -> UUID = { UUID() }
    ) {
        self.eventId = eventId
        self.registration = registration
        self.sessionDayId = sessionDayId
        self.repository = repository
        self.rosters = rosters
        self.session = session
        self.profile = profile
        self.isOnline = isOnline
        self.now = now
        keys = RetryKey(makeKey: makeKey)
        generation = session.generation
        balanceDueCents = registration.amountDueCents
        amountText = Money.pesosText(registration.amountDueCents)
    }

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
        return unknownOutcome ? BoxOfficeText.noPermissionWithUnknown : BoxOfficeText.noPermission
    }

    /// Se puede cambiar lo escrito o salir.
    public var canEdit: Bool { !isSending && !unknownOutcome && recorded == nil }

    /// Se ofrece cobrar solo una parte: mientras la API no diga que este registro se paga completo.
    public var offersPartial: Bool { !partialRefused && balanceDueCents > 1 }

    /// Lo que se cobraría: todo el saldo, o lo escrito. `nil` si lo escrito no es un monto.
    public var amountCents: Int? {
        partial ? Money.cents(fromPesos: amountText) : balanceDueCents
    }

    /// «Cobrar $250».
    public var chargeTitle: String {
        amountCents.map { "Cobrar \(Fmt.money($0))" } ?? "Cobrar"
    }

    /// La API dijo que ya no se le puede cobrar: cancelado, ya pagado o vencido sin lugar. Solo queda cerrar.
    public var cannotPay: Bool {
        switch refusal?.reason {
        case .notPayable?, .nothingDue?, .noRoom?: true
        default: false
        }
    }

    /// Quedó pagado: ya puede entrar.
    public var isPaid: Bool { recorded?.status == .confirmed }

    /// Después de cobrar: «Pagado · total $700 · pagado $700» o «Quedan $300 por pagar».
    public var summary: String? {
        guard let recorded else { return nil }
        let figures = "Total \(Fmt.money(recorded.totalCents)) · pagado \(Fmt.money(recorded.amountPaidCents))"
        return recorded.status == .confirmed
            ? "Pagado. \(figures)."
            : "Quedan \(Fmt.money(recorded.balanceDueCents)) por pagar. \(figures)."
    }

    // MARK: - Cobrar

    /// «Cobrar $250»: revisa el monto y el folio, y manda el pago con su llave.
    public func pay() async {
        guard canEdit, hasPermission, !cannotPay else { return }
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
        await send(PaymentAttempt(request: request))
    }

    /// «Revisar»: el cobro sin respuesta, igual y con la misma llave.
    public func review() async {
        guard unknownOutcome, !isSending, let lastAttempt, session.generation == generation else { return }
        await send(lastAttempt)
    }

    /// «Salir sin revisar», ya confirmado.
    public func abandonUnknown() {
        guard unknownOutcome, !isSending else { return }
        unknownOutcome = false
        lastAttempt = nil
        problem = nil
    }

    private func send(_ attempt: PaymentAttempt) async {
        guard !isSending else { return }
        let key = keys.key(for: attempt)
        isSending = true
        lastAttempt = attempt
        defer { isSending = false }
        do {
            let outcome = try await repository.recordPayment(attempt.request, idempotencyKey: key)
            keys.answered(attempt)
            lastAttempt = nil
            guard session.generation == generation else { return }
            unknownOutcome = false
            problem = nil
            switch outcome {
            case .recorded(let recorded):
                await rosters.paid(recorded, eventId: eventId)
                guard session.generation == generation else { return }
                self.recorded = recorded
                balanceDueCents = recorded.balanceDueCents
                refusal = nil
            case .refused(let refusal):
                self.refusal = refusal
                switch refusal.reason {
                case .partialNotAllowed:
                    partialRefused = true
                    partial = false
                case .amountTooLarge:
                    balanceDueCents = refusal.balanceDueCents
                    amountText = Money.pesosText(refusal.balanceDueCents)
                case .notPayable, .nothingDue, .noRoom, .unknown:
                    break
                }
                problem = BoxOfficeText.refusal(refusal)
            }
        } catch {
            guard session.generation == generation else { return }
            if ChargeError.isAnswer(error) {
                keys.answered(attempt)
                lastAttempt = nil
                unknownOutcome = false
                if let rejected = error as? StaffRejected {
                    let fields = BoxOfficeViewModel.fields(rejected.fields)
                    fieldErrors = fields["reference"].map { ["reference": $0] } ?? [:]
                    problem = fieldErrors.isEmpty ? rejected.message : nil
                } else {
                    let appError = AppError(error)
                    problem = appError.reason == .offline ? BoxOfficeText.offline : StaffText.failure(appError, doing: "cobrar")
                }
            } else {
                unknownOutcome = true
                problem = BoxOfficeText.unknown
            }
        }
    }
}
