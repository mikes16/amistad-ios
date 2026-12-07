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
    /// La hoja no pudo cobrar (o no llegó a abrirse); el texto es para mostrar. El cobro pudo salir de todos
    /// modos: antes de decir que no se pagó, se le pregunta a la API.
    case failed(message: String)
}

/// La hoja de pago con tarjeta. La implementa la app (con Stripe, en un solo archivo); aquí no se sabe de
/// Stripe.
@MainActor
public protocol CardPaymentSheet: AnyObject {
    /// Si la app puede cobrar con tarjeta ahora: tiene llave publicable.
    var isAvailable: Bool { get }
    /// Presenta la hoja para este cobro y espera a que se cierre. Siempre regresa: si la hoja no llega a
    /// presentarse, contesta `failed` con un texto.
    func present(clientSecret: String) async -> CardSheetResult
    /// Cierra la hoja si está abierta (la sesión terminó); `present` contesta `canceled` sin esperar, porque
    /// quien cobraba ya no muestra el resultado.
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
        /// Cuántas veces se pregunta, si la hoja falla, si el cobro entró de todos modos.
        public var failureChecks: Int

        public init(pollInterval: Duration, confirmationAttempts: Int, secretAttempts: Int, failureChecks: Int = 2) {
            self.pollInterval = pollInterval
            self.confirmationAttempts = confirmationAttempts
            self.secretAttempts = secretAttempts
            self.failureChecks = failureChecks
        }

        /// Cada 2 segundos: el `clientSecret` hasta 10 segundos, la confirmación hasta 30 y, si la hoja falla,
        /// hasta 4 antes de decir que no se pagó.
        public static let standard = Timing(pollInterval: .seconds(2), confirmationAttempts: 15, secretAttempts: 5, failureChecks: 2)
    }

    /// Por qué no se pagó.
    public enum NotPaid: Hashable, Sendable {
        /// La persona cerró la hoja (o se dejó de esperar antes de abrirla).
        case canceled
        /// La hoja no pudo cobrar, con su texto, y la API tampoco vio entrar el cobro.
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
        /// El apartado venció, o el registro se canceló (`status` dice cuál), antes de confirmarse el pago.
        /// `afterPaying`: la hoja ya había terminado, así que el cobro pudo entrar tarde (la API lo confirma si
        /// todavía hay lugar o lo devuelve completo).
        case expired(RegistrationDetails, afterPaying: Bool)
        /// El registro no está apartado para pagar: en lista de espera, o en un estado que esta versión no conoce.
        /// No se abre la hoja; se muestra como está.
        case notPayable(RegistrationDetails)
        /// La sesión cambió mientras tanto: no se muestra nada.
        case sessionChanged
    }

    /// Cómo terminó una espera entre preguntas.
    private enum Wait {
        case ready
        /// La sesión cambió: no se sigue.
        case sessionChanged
        /// Se canceló la espera (nadie espera ya la respuesta), con la misma sesión.
        case cancelled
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
    /// `payRegistration`). Con la misma llave, la API contesta el registro como está ahora: puede llegar ya
    /// pagado, vencido o cancelado, y entonces no se abre la hoja.
    ///
    /// - Parameters:
    ///   - onConfirming: se llama cuando la hoja termina el pago y empieza a preguntarse a la API si ya se
    ///     confirmó.
    ///   - onChecking: se llama cuando la hoja falla y se le pregunta a la API si el cobro entró de todos modos
    ///     (la hoja no terminó el pago: no es «confirmando»).
    public func pay(
        _ registration: RegistrationDetails,
        onConfirming: () -> Void = {},
        onChecking: () -> Void = {}
    ) async -> Outcome {
        let generation = session.generation
        var current = registration
        if let done = settled(current, paying: current.payment?.id, afterSheet: false) { return done }
        if holdPassed(current) { return .expired(current, afterPaying: false) }

        // El `clientSecret` puede llegar `null` un momento: la API crea el cobro en Stripe después de guardar.
        var attempts = 0
        while openSecret(current) == nil {
            guard attempts < timing.secretAttempts else { return .notPaid(current, .unavailable) }
            attempts += 1
            switch await wait(generation) {
            case .ready: break
            case .sessionChanged: return .sessionChanged
            // Nadie espera ya y la hoja no se abrió: no se pagó.
            case .cancelled: return .notPaid(current, .canceled)
            }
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
            onChecking()
            return await checkAfterFailure(current, paying: payment.id, message: message, generation: generation)
        case .completed:
            submitted.insert(payment.id)
            onConfirming()
            return await confirm(current, paying: payment.id, generation: generation)
        }
    }

    // MARK: - Privado

    /// La hoja terminó: la verdad es el registro. Se pregunta hasta que cambie o hasta el tope.
    private func confirm(
        _ registration: RegistrationDetails,
        paying paymentId: RegistrationDetails.Payment.ID,
        generation: Int
    ) async -> Outcome {
        var current = registration
        for _ in 0 ..< timing.confirmationAttempts {
            switch await wait(generation) {
            case .ready: break
            case .sessionChanged: return .sessionChanged
            // Nadie espera ya, pero la hoja terminó: lo honesto es que se está confirmando.
            case .cancelled: return .processing(current)
            }
            guard let fresh = try? await registrations.registration(id: current.id) else { continue }
            guard isCurrent(generation) else { return .sessionChanged }
            current = fresh
            if let done = settled(current, paying: paymentId, afterSheet: true) { return done }
        }
        return .processing(current)
    }

    /// La hoja falló, pero el cobro pudo salir antes de fallar (se cayó la red al volver) o ya estar terminado
    /// (la hoja se abrió sobre un pago que otra hoja completó): antes de decir que no se pagó, se le pregunta a
    /// la API unas pocas veces. Si el registro o ese pago ya cambiaron, eso se contesta; si no, no se pagó, con
    /// el texto de la hoja.
    private func checkAfterFailure(
        _ registration: RegistrationDetails,
        paying paymentId: RegistrationDetails.Payment.ID,
        message: String,
        generation: Int
    ) async -> Outcome {
        var current = registration
        checks: for _ in 0 ..< timing.failureChecks {
            switch await wait(generation) {
            case .ready: break
            case .sessionChanged: return .sessionChanged
            case .cancelled: break checks
            }
            guard let fresh = try? await registrations.registration(id: current.id) else { continue }
            guard isCurrent(generation) else { return .sessionChanged }
            current = fresh
            // Como antes de la hoja: un rechazo que todavía se puede reintentar no cuenta.
            if let done = settled(current, paying: paymentId, afterSheet: false) { return done }
        }
        return holdPassed(current) ? .expired(current, afterPaying: false) : .notPaid(current, .failed(message))
    }

    private func isCurrent(_ generation: Int) -> Bool {
        session.isSignedIn && session.generation == generation
    }

    /// Espera antes de volver a preguntar, y dice si se puede seguir.
    private func wait(_ generation: Int) async -> Wait {
        do {
            try await sleep(timing.pollInterval)
        } catch {
            return isCurrent(generation) ? .cancelled : .sessionChanged
        }
        return isCurrent(generation) ? .ready : .sessionChanged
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
    /// se puede reintentar no cuenta: se abre la hoja otra vez sobre el mismo pago; y lo que no es un apartado
    /// (lista de espera, un estado desconocido) no se cobra. Después de la hoja, solo cuenta lo que diga el
    /// registro o ese mismo pago.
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
        case .waitlisted, .unknown:
            guard afterSheet else { return .notPayable(registration) }
            return paymentSettled(registration, paying: paymentId, afterSheet: afterSheet)
        case .pendingPayment:
            return paymentSettled(registration, paying: paymentId, afterSheet: afterSheet)
        }
    }

    /// Lo que dice el pago que se cobraba (el mismo `id`; otro pago no cuenta).
    private func paymentSettled(
        _ registration: RegistrationDetails,
        paying paymentId: RegistrationDetails.Payment.ID?,
        afterSheet: Bool
    ) -> Outcome? {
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
