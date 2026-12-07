import AmistadCore
import Foundation

/// Cómo se cerró la hoja de pago con tarjeta.
///
/// `completed` no quiere decir que se cobró: el cobro puede seguir en proceso, o fallar después. Lo que vale
/// es el estado del registro, que la API cambia cuando Stripe le avisa.
public enum CardSheetResult: Hashable, Sendable {
    case completed
    /// La persona cerró la hoja sin pagar.
    case canceled
    /// La hoja no pudo cobrar; el texto es para mostrar.
    case failed(message: String)
}

/// La hoja de pago con tarjeta. La implementa la app (con Stripe, en un solo archivo); aquí no se sabe de
/// Stripe.
@MainActor
public protocol CardPaymentSheet: AnyObject {
    /// Si la app puede cobrar con tarjeta ahora: tiene llave publicable.
    var isAvailable: Bool { get }
    /// Presenta la hoja para este cobro y espera a que se cierre.
    func present(clientSecret: String) async -> CardSheetResult
    /// Cierra la hoja si está abierta (la sesión terminó); `present` contesta `canceled`.
    func dismiss()
}

/// Los pagos que la hoja dio por terminados y la API todavía puede estar confirmando. Mientras uno siga
/// pendiente, no se ofrece pagar otra vez: se dice que se está confirmando. La app arma uno solo y lo pasa a
/// quien cobra y a quien muestra un registro.
@MainActor
public final class SubmittedCardPayments {
    private var ids: Set<RegistrationDetails.Payment.ID> = []

    public init() {}

    public func insert(_ id: RegistrationDetails.Payment.ID) {
        ids.insert(id)
    }

    /// La hoja terminó este pago y la API todavía no dice cómo quedó.
    public func isConfirming(_ payment: RegistrationDetails.Payment?) -> Bool {
        guard let payment, payment.status == .pending else { return false }
        return ids.contains(payment.id)
    }
}

/// Cobra con tarjeta el pago abierto de un registro: espera el `clientSecret`, abre la hoja y, si la hoja
/// termina, le pregunta a la API (`registration(id)`) hasta que el registro cambie. El resultado de la hoja
/// nunca se toma como «pagado».
///
/// Todo anota la sesión con que empezó: si cambia, no se sigue y contesta `sessionChanged`.
@MainActor
public final class CardCheckout {
    /// Cuánto se espera y cuántas veces se pregunta.
    public struct Timing: Sendable {
        /// Entre una pregunta y la siguiente.
        public var pollInterval: Duration
        /// Cuántas veces se pregunta, después de la hoja, si ya se confirmó.
        public var confirmationAttempts: Int
        /// Cuántas veces se pregunta por el `clientSecret` si todavía no llega.
        public var secretAttempts: Int

        public init(pollInterval: Duration, confirmationAttempts: Int, secretAttempts: Int) {
            self.pollInterval = pollInterval
            self.confirmationAttempts = confirmationAttempts
            self.secretAttempts = secretAttempts
        }

        /// Cada 2 segundos: el `clientSecret` hasta 10 segundos, la confirmación hasta 30.
        public static let standard = Timing(pollInterval: .seconds(2), confirmationAttempts: 15, secretAttempts: 5)
    }

    /// Por qué no se pagó.
    public enum NotPaid: Hashable, Sendable {
        /// La persona cerró la hoja.
        case canceled
        /// La hoja no pudo cobrar, con su texto.
        case failed(String)
        /// La API no dio con qué cobrar (`clientSecret`) a tiempo.
        case unavailable
        /// La hoja terminó, pero Stripe rechazó el cobro después.
        case declined(reason: String?)
    }

    /// Cómo terminó.
    public enum Outcome: Hashable, Sendable {
        /// Se cobró: el registro quedó confirmado, o apartado con su anticipo pagado.
        case paid(RegistrationDetails)
        /// La hoja terminó, pero la API todavía no lo confirma. No se ofrece pagar otra vez.
        case processing(RegistrationDetails)
        /// No se pagó; el registro sigue apartado.
        case notPaid(RegistrationDetails, NotPaid)
        /// El apartado venció (o el registro dejó de estar activo) antes de confirmarse el pago. `afterPaying`:
        /// la hoja ya había terminado, así que el cobro pudo entrar tarde (la API lo confirma si todavía hay lugar
        /// o lo devuelve completo).
        case expired(RegistrationDetails, afterPaying: Bool)
        /// La sesión cambió mientras tanto: no se muestra nada.
        case sessionChanged
    }

    private let registrations: any MyRegistrationsRepository
    private let sheet: any CardPaymentSheet
    private let session: any SessionStatus
    private let submitted: SubmittedCardPayments
    private let timing: Timing
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - sleep: cómo se espera entre preguntas; las pruebas no esperan.
    ///   - now: la hora de ahora, para el apartado; las pruebas la fijan.
    public init(
        registrations: any MyRegistrationsRepository,
        sheet: any CardPaymentSheet,
        session: any SessionStatus,
        submitted: SubmittedCardPayments,
        timing: Timing = .standard,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.registrations = registrations
        self.sheet = sheet
        self.session = session
        self.submitted = submitted
        self.timing = timing
        self.sleep = sleep
        self.now = now
    }

    /// Si la app puede cobrar con tarjeta ahora (tiene llave publicable).
    public var isAvailable: Bool { sheet.isAvailable }

    /// La hoja ya terminó este pago y la API todavía no dice cómo quedó: no se ofrece pagar otra vez.
    public func isConfirming(_ payment: RegistrationDetails.Payment?) -> Bool {
        submitted.isConfirming(payment)
    }

    /// Cobra el pago abierto de `registration`, como lo acaba de dar la API (`createRegistration` o
    /// `payRegistration`).
    ///
    /// - Parameter onConfirming: se llama cuando la hoja termina y empieza a preguntarse si ya se confirmó.
    public func pay(_ registration: RegistrationDetails, onConfirming: () -> Void = {}) async -> Outcome {
        let generation = session.generation
        var current = registration
        if let done = settled(current, paying: current.payment?.id, afterSheet: false) { return done }
        if holdPassed(current) { return .expired(current, afterPaying: false) }

        // El `clientSecret` puede llegar `null` un momento: la API crea el cobro en Stripe después de guardar.
        var attempts = 0
        while openSecret(current) == nil {
            guard attempts < timing.secretAttempts else { return .notPaid(current, .unavailable) }
            attempts += 1
            guard await wait(generation) else { return .sessionChanged }
            if let fresh = try? await registrations.registration(id: current.id) {
                guard isCurrent(generation) else { return .sessionChanged }
                current = fresh
            }
            if let done = settled(current, paying: current.payment?.id, afterSheet: false) { return done }
            if holdPassed(current) { return .expired(current, afterPaying: false) }
        }
        guard let payment = current.payment, let secret = openSecret(current) else {
            return .notPaid(current, .unavailable)
        }

        let result = await sheet.present(clientSecret: secret)
        guard isCurrent(generation) else { return .sessionChanged }
        switch result {
        case .canceled:
            return holdPassed(current) ? .expired(current, afterPaying: false) : .notPaid(current, .canceled)
        case .failed(let message):
            return holdPassed(current) ? .expired(current, afterPaying: false) : .notPaid(current, .failed(message))
        case .completed:
            submitted.insert(payment.id)
            onConfirming()
        }

        // La hoja terminó: la verdad es el registro.
        for _ in 0 ..< timing.confirmationAttempts {
            guard await wait(generation) else { return .sessionChanged }
            guard let fresh = try? await registrations.registration(id: current.id) else { continue }
            guard isCurrent(generation) else { return .sessionChanged }
            current = fresh
            if let done = settled(current, paying: payment.id, afterSheet: true) { return done }
        }
        return .processing(current)
    }

    // MARK: - Privado

    private func isCurrent(_ generation: Int) -> Bool {
        session.isSignedIn && session.generation == generation
    }

    /// Espera antes de volver a preguntar. `false` si la sesión cambió o se canceló la espera.
    private func wait(_ generation: Int) async -> Bool {
        do {
            try await sleep(timing.pollInterval)
        } catch {
            return false
        }
        return isCurrent(generation)
    }

    /// Con qué cobrar: el `clientSecret` del pago abierto, si lo hay.
    private func openSecret(_ registration: RegistrationDetails) -> String? {
        guard let payment = registration.payment, payment.status == .pending || payment.status == .failed else {
            return nil
        }
        return payment.clientSecret.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Ya pasó la hora del apartado de tarjeta.
    private func holdPassed(_ registration: RegistrationDetails) -> Bool {
        guard registration.status == .pendingPayment, let holdExpiresAt = registration.holdExpiresAt else { return false }
        return holdExpiresAt <= now()
    }

    /// Si el registro ya cambió: confirmado, el pago que se cobraba entró (un anticipo deja el registro
    /// apartado, con su fecha límite), o dejó de estar activo. Antes de la hoja, un pago rechazado que todavía
    /// se puede reintentar no cuenta: se abre la hoja otra vez sobre el mismo pago.
    private func settled(
        _ registration: RegistrationDetails,
        paying paymentId: RegistrationDetails.Payment.ID?,
        afterSheet: Bool
    ) -> Outcome? {
        switch registration.status {
        case .confirmed:
            return .paid(registration)
        case .expired, .cancelled:
            return .expired(registration, afterPaying: afterSheet)
        case .pendingPayment, .waitlisted, .unknown:
            guard let paymentId, let payment = registration.payment, payment.id == paymentId else { return nil }
            switch payment.status {
            case .succeeded: return .paid(registration)
            case .failed where afterSheet || payment.clientSecret == nil:
                return .notPaid(registration, .declined(reason: payment.failureReason))
            case .cancelled: return .notPaid(registration, .unavailable)
            case .pending, .failed, .unknown: return nil
            }
        }
    }
}
