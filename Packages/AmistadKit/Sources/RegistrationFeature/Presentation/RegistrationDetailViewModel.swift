import AmistadCore
import Foundation
import Observation

/// Un registro completo: estado, personas, lo pagado y lo que falta, las reglas con que se hizo y la entrada a
/// sus boletos. Desde aquí se cancela.
///
/// Cancelar pregunta primero a la API si se puede y cuánto se devolvería (`cancellationQuote`); con eso se
/// pide confirmar y, al confirmar, se cancela (`cancelRegistration`). Las dos preguntas son diálogos del
/// sistema, no hojas.
@MainActor
@Observable
public final class RegistrationDetailViewModel {
    /// El diálogo que se muestra.
    public enum Dialog: Equatable, Sendable {
        /// «¿Cancelar tu registro?», con lo que se devolvería.
        case confirmCancellation(message: String)
        /// Un aviso: no se puede cancelar, ya se canceló o algo falló.
        case notice(title: String, message: String)
    }

    public let id: MyRegistration.ID
    /// El título mientras carga, si se llegó desde una lista.
    public let initialTitle: String?
    public var dialog: Dialog?
    public private(set) var isCancelling = false

    /// El registro, y de qué sesión es.
    private var loaded: (state: ViewState<RegistrationContent>, generation: Int)?
    private let repository: any MyRegistrationsRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let cancel: CancelRegistration

    /// - Parameters:
    ///   - registration: el registro como venía en la lista, si se llegó desde una.
    ///   - makeKey: cómo se crea cada llave de idempotencia; las pruebas las fijan.
    public init(
        id: MyRegistration.ID,
        registration: MyRegistration? = nil,
        repository: any MyRegistrationsRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        makeKey: @escaping () -> UUID = { UUID() }
    ) {
        self.id = id
        initialTitle = registration?.event.title.localized
        self.repository = repository
        self.session = session
        self.changes = changes
        cancel = CancelRegistration(repository: repository, makeKey: makeKey)
    }

    /// Cambia al entrar o salir y cada vez que me registro o cancelo: el registro vuelve a cargar.
    public var reloadKey: [Int] { [session.generation, changes.version] }

    /// El registro. El de otra sesión no cuenta.
    public var state: ViewState<RegistrationContent> {
        guard session.isSignedIn else { return .failed(AppError(.unauthenticated)) }
        guard let loaded, loaded.generation == session.generation else { return .loading }
        return loaded.state
    }

    public func load() async {
        guard session.isSignedIn else { return }
        let generation = session.generation
        let version = changes.version
        var state = loaded.flatMap { $0.generation == generation ? $0.state : nil } ?? .loading
        state.startLoading()
        loaded = (state, generation)
        do {
            let registration = try await repository.registration(id: id)
            guard session.generation == generation, changes.version == version else { return }
            loaded = (.loaded(RegistrationContent(registration)), generation)
        } catch {
            guard session.generation == generation, changes.version == version else { return }
            state.fail(with: error)
            loaded = (state, generation)
        }
    }

    /// «Cancelar registro»: pregunta si se puede y cuánto se devolvería, y pide confirmar.
    public func requestCancellation() async {
        guard let content = state.value, content.canCancel, !isCancelling else { return }
        let generation = session.generation
        isCancelling = true
        defer { isCancelling = false }
        do {
            let quote = try await repository.cancellationQuote(for: id)
            guard session.generation == generation else { return }
            if quote.allowed {
                dialog = .confirmCancellation(message: Self.confirmation(quote, paid: content.amountPaid))
            } else {
                dialog = .notice(title: "No se puede cancelar", message: Self.text(for: quote.refusal ?? .unknown))
            }
        } catch {
            guard session.generation == generation else { return }
            dialog = .notice(title: "No pudimos revisar tu registro", message: AppError(error).message)
        }
    }

    /// Confirmó en el diálogo. Si falla sin respuesta, confirmar otra vez repite la llave.
    public func confirmCancellation() async {
        guard !isCancelling else { return }
        let generation = session.generation
        isCancelling = true
        defer { isCancelling = false }
        do {
            let outcome = try await cancel(id)
            guard session.generation == generation else { return }
            switch outcome {
            case .cancelled(let refund, let registration):
                loaded = (.loaded(RegistrationContent(registration)), generation)
                changes.record()
                dialog = .notice(
                    title: "Cancelamos tu registro",
                    message: refund > 0
                        ? "Te devolveremos \(Fmt.money(refund)). El reembolso puede tardar unos días."
                        : "Los lugares quedaron libres."
                )
            case .notAllowed(let refusal):
                dialog = .notice(title: "No se puede cancelar", message: Self.text(for: refusal))
            }
        } catch {
            guard session.generation == generation else { return }
            dialog = .notice(title: "No pudimos cancelar tu registro", message: AppError(error).message)
        }
    }

    // MARK: - Privado

    private static func confirmation(_ quote: CancellationQuote, paid: Int) -> String {
        let release = "Se liberan los lugares de todas las personas del registro."
        if quote.refund > 0 {
            return "\(release) Te devolveremos \(Fmt.money(quote.refund)) (\(quote.refundPercent) %)."
        }
        if paid > 0 {
            return "\(release) Según las reglas del evento, ya no hay reembolso."
        }
        return release
    }

    static func text(for refusal: CancellationRefusal) -> String {
        switch refusal {
        case .noRules: return "Este registro solo lo puede cancelar la iglesia. Pide ayuda en la recepción."
        case .tooLate: return "Ya pasó el plazo para cancelar este registro."
        case .started: return "El evento ya empezó."
        case .notActive: return "Este registro ya no está activo."
        case .unknown: return "Este registro no se puede cancelar desde la app."
        }
    }
}

/// Un registro, ya en textos.
public struct RegistrationContent: Equatable, Sendable {
    /// Una persona del registro.
    public struct Person: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        /// «$250» o «Sin costo».
        public let amount: String
        /// Ya no ocupa lugar (se canceló o venció).
        public let isInactive: Bool
    }

    public let title: String
    /// «Sábado 12 de diciembre», o del primero al último día.
    public let date: String?
    public let badge: StatusBadge?
    public let people: [Person]
    /// «$500» o «Sin costo».
    public let total: String
    /// «$250 pagados», si se ha pagado algo.
    public let paid: String?
    /// «Falta pagar $250», si falta.
    public let balance: String?
    /// «Paga antes del sábado 12 de diciembre, 6:00 p.m.», si es un apartado.
    public let payBy: String?
    /// «En efectivo en la iglesia».
    public let paymentMethod: String?
    /// Las reglas con que se hizo: cancelación, reembolsos, el apartado.
    public let terms: [String]
    /// Para «Ver boletos».
    public let registration: MyRegistration
    /// Boletos activos.
    public let ticketCount: Int
    /// Se puede pedir cancelar (la API decide si se puede).
    public let canCancel: Bool
    let amountPaid: Int

    init(_ details: RegistrationDetails) {
        let event = details.event
        title = event.title.localized
        if let start = event.startsOn.date {
            if event.endsOn != event.startsOn, let end = event.endsOn.date {
                date = "\(Fmt.longDay(start)) al \(Fmt.longDayInSentence(end))"
            } else {
                date = Fmt.longDay(start)
            }
        } else {
            date = nil
        }
        registration = details.summary
        badge = StatusBadge(details.summary)
        people = details.attendees.map {
            Person(id: $0.id, name: $0.name, amount: $0.amount == 0 ? "Sin costo" : Fmt.money($0.amount), isInactive: !$0.isActive)
        }
        total = details.total == 0 ? "Sin costo" : Fmt.money(details.total)
        amountPaid = details.amountPaid
        paid = details.amountPaid > 0 ? "\(Fmt.money(details.amountPaid)) pagados" : nil
        balance = details.balanceDue > 0 ? "Falta pagar \(Fmt.money(details.balanceDue))" : nil
        let pending = details.status == .pendingPayment
        payBy = pending ? details.payBy.map { "Paga antes del \(Fmt.dayAndTimeInSentence($0))" } : nil
        paymentMethod = details.paymentMethod.flatMap { method in
            switch method {
            case .cash: return "En efectivo en la iglesia"
            case .terminal: return "Con tarjeta en la iglesia"
            case .card: return "Con tarjeta en la app"
            case .unknown: return nil
            }
        }
        terms = Self.terms(details.terms, pending: pending, paid: details.amountPaid > 0)
        ticketCount = details.summary.activeTickets.count
        canCancel = (details.status == .confirmed || pending) && !event.cancelled
    }

    /// Las reglas, como las aplica la API: con algo pagado, se cancela hasta el último escalón y se devuelve el
    /// porcentaje del escalón; sin nada pagado, hasta que empieza el evento.
    private static func terms(_ terms: RegistrationDetails.Terms, pending: Bool, paid: Bool) -> [String] {
        var lines: [String] = []
        if !terms.cancelByAttendee {
            lines.append("Solo la iglesia puede cancelar este registro.")
        } else {
            for step in terms.cancellationSteps {
                let hours = step.untilHoursBefore
                let when = hours % 24 == 0
                    ? (hours == 24 ? "1 día" : "\(hours / 24) días")
                    : (hours == 1 ? "1 hora" : "\(hours) horas")
                let refund = step.refundPercent == 0 ? "sin reembolso" : "se devuelve el \(step.refundPercent) %"
                lines.append("Si cancelas hasta \(when) antes del evento, \(refund).")
            }
            if !paid {
                lines.append("Mientras no hayas pagado nada, puedes cancelar hasta que empiece el evento.")
            } else if terms.cancellationSteps.isEmpty {
                lines.append("Como ya pagaste, solo la iglesia puede cancelar este registro.")
            }
        }
        if pending {
            lines.append(
                terms.keepsPrice
                    ? "Tu apartado conserva el precio con el que te registraste."
                    : "Si el precio cambia antes de que pagues, pagarás el precio vigente."
            )
            if paid, !terms.depositRefundable {
                lines.append("El anticipo no se devuelve si cancelas.")
            }
        }
        return lines
    }
}
