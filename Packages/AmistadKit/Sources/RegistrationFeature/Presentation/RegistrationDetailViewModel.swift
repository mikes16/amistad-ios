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
    /// Abriendo el pago, con la hoja abierta o confirmándolo.
    public private(set) var isPaying = false

    /// El registro, y de qué sesión es.
    private var loaded: (state: ViewState<RegistrationContent>, generation: Int)?
    private let repository: any MyRegistrationsRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let cancel: CancelRegistration
    private let pay: PayRegistration
    private let checkout: CardCheckout?
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date
    /// Lo que se debe ahora según la API (`priceChanged`: cambió el precio o entró un pago): lo que se espera pagar.
    private var repricedBalance: Int?
    /// La API contestó que este registro ya no se paga (`HoldExpired`): no se vuelve a ofrecer pagarlo.
    private var payClosed = false

    /// - Parameters:
    ///   - registration: el registro como venía en la lista, si se llegó desde una.
    ///   - checkout: el cobro con tarjeta; `nil` si la app no lo tiene.
    ///   - makeKey: cómo se crea cada llave de idempotencia; las pruebas las fijan.
    ///   - sleep: cómo se espera mientras se confirma un pago; las pruebas no esperan.
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        id: MyRegistration.ID,
        registration: MyRegistration? = nil,
        repository: any MyRegistrationsRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        checkout: CardCheckout? = nil,
        makeKey: @escaping () -> UUID = { UUID() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.now = now
        self.sleep = sleep
        self.checkout = checkout
        pay = PayRegistration(repository: repository, makeKey: makeKey)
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
            loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
            // Lo que dijo un `priceChanged` anterior no sobrevive a otra lectura: se manda lo leído (si volvió a cambiar,
            // la API lo dice otra vez).
            repricedBalance = nil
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
                let refusal = quote.refusal ?? .unknown
                dialog = .notice(title: "No se puede cancelar", message: Self.text(for: refusal))
                // Ya no está activo (lo canceló otro intento, o la iglesia): el registro vuelve a cargar.
                if refusal == .notActive { changes.record() }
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
                loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
                changes.record()
                dialog = .notice(
                    title: "Cancelamos tu registro",
                    message: refund > 0
                        ? "Te devolveremos \(Fmt.money(refund)). El reembolso puede tardar unos días."
                        : "Los lugares quedaron libres."
                )
            case .notAllowed(let refusal):
                dialog = .notice(title: "No se puede cancelar", message: Self.text(for: refusal))
                if refusal == .notActive { changes.record() }
            }
        } catch {
            guard session.generation == generation else { return }
            dialog = .notice(title: "No pudimos cancelar tu registro", message: AppError(error).message)
            // Pudo llegar: el registro (y lo que muestra mis registros) vuelve a cargar. La llave se queda para
            // el reintento.
            changes.record()
        }
    }

    // MARK: - Pagar con tarjeta

    /// «Pagar $250 con tarjeta», «Pagar anticipo de $100» o, si ya no falta nada, «Confirmar registro», a la hora `now`:
    /// lo que falta, si se puede pagar
    /// desde la app. `nil` si no: ya pagado, las reglas no aceptan tarjeta, la app no cobra con tarjeta, venció
    /// el apartado o el plazo, la iglesia canceló el evento, la API ya dijo que no se paga (`HoldExpired`), o se está
    /// confirmando un pago que la hoja ya terminó. La pantalla lo pide con su reloj: el botón desaparece cuando vence.
    public func payTitle(at now: Date) -> String? {
        guard let content = state.value, let checkout, checkout.isAvailable, !payClosed else { return nil }
        let details = content.details
        guard details.status == .pendingPayment, details.balanceDue > 0 || repricedBalance == 0,
              details.terms.paymentMethods.contains(.card),
              !details.summary.cancelledByChurch, !checkout.isConfirming(details.payment) else { return nil }
        if let holdExpiresAt = details.holdExpiresAt, holdExpiresAt <= now { return nil }
        if let payBy = details.payBy, details.holdExpiresAt == nil, payBy <= now { return nil }
        // Ya no falta nada (el precio bajó por debajo de lo pagado): se confirma sin cobrar (`expectedBalanceDue` 0).
        if repricedBalance == 0 { return Self.confirmTitle }
        if let payment = details.payment, payment.isDeposit, payment.status == .pending || payment.status == .failed {
            return "Pagar anticipo de \(Fmt.money(payment.amount))"
        }
        return "Pagar \(Fmt.money(repricedBalance ?? details.balanceDue)) con tarjeta"
    }

    /// La hoja ya terminó un pago de este registro y la API todavía no lo confirma: «Estamos confirmando tu pago».
    public var isConfirmingPayment: Bool {
        guard let content = state.value, let checkout else { return false }
        return checkout.isConfirming(content.details.payment)
    }

    /// Paga con tarjeta lo que falta: `payRegistration` abre (o reabre) el pago y `CardCheckout` cobra. Tocar dos
    /// veces no abre dos hojas.
    public func payByCard() async {
        guard payTitle(at: now()) != nil, !isPaying, let content = state.value, let checkout else { return }
        let generation = session.generation
        isPaying = true
        defer { isPaying = false }
        let request = PayRequest(registrationId: id, expectedBalanceDue: repricedBalance ?? content.details.balanceDue)
        do {
            let outcome = try await pay(request)
            guard session.generation == generation else { return }
            switch outcome {
            case .registration(let registration):
                repricedBalance = nil
                loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
                // `CardCheckout` mira la sesión después de cada espera: si cambió, contesta `sessionChanged`.
                show(await checkout.pay(registration), generation: generation)
            case .holdExpired(let message):
                // Ya no se paga: venció, o el registro, su función o su evento se cancelaron (el `message` de la API dice
                // cuál, también de un registro ya cancelado). No se vuelve a ofrecer; el registro vuelve a cargar
                // (`changes`).
                payClosed = true
                changes.record()
                dialog = .notice(title: "Ya no se puede pagar", message: Fmt.sentence(message))
            case .paymentFailed(_, let message):
                dialog = .notice(title: "No pudimos cobrar", message: Fmt.sentence(message))
            case .paymentMethodNotAllowed:
                dialog = .notice(title: "No se puede pagar con tarjeta", message: "Este registro ya no acepta pago con tarjeta. Paga en la iglesia.")
            case .priceChanged(let newTotal, let newBalanceDue):
                await repriced(newTotal: newTotal, newBalanceDue: newBalanceDue, shown: content.details, generation: generation)
            }
        } catch {
            guard session.generation == generation else { return }
            dialog = .notice(title: "No pudimos abrir el pago", message: AppError(error).message)
        }
    }

    /// Mientras se confirma un pago que la hoja ya terminó, el registro vuelve a cargar solo, hasta que cambie (o
    /// hasta `attempts` veces).
    public func watchConfirmation(every interval: Duration = .seconds(5), attempts: Int = 60) async {
        for _ in 0 ..< attempts {
            guard isConfirmingPayment else { return }
            do {
                try await sleep(interval)
            } catch {
                return
            }
            await load()
        }
    }

    // MARK: - Privado

    /// `priceChanged` al pagar: lo que se debe ya no es lo que se vio (cambió el precio, o alguien pagó una parte en la
    /// puerta). No se cobró nada. Se vuelve a leer el registro, para mostrar lo pagado de ahora, y lo que se muestra y
    /// se manda en el siguiente intento es lo que la API dice que se debe (`newBalanceDue`). Sin él (una API anterior),
    /// el total nuevo menos lo pagado según el registro recién leído, nunca según el que se tenía.
    private func repriced(newTotal: Int, newBalanceDue: Int?, shown: RegistrationDetails, generation: Int) async {
        let fresh = try? await repository.registration(id: id)
        guard session.generation == generation else { return }
        if let fresh {
            loaded = (.loaded(RegistrationContent(fresh, now: now())), generation)
        }
        let balance = newBalanceDue ?? max(0, newTotal - (fresh ?? shown).amountPaid)
        repricedBalance = balance
        let title = newTotal == shown.total ? "Lo que debes cambió" : "El precio cambió"
        dialog = .notice(
            title: title,
            message: balance > 0
                ? "Ahora falta pagar \(Fmt.money(balance)). Revisa y paga de nuevo."
                : "Ya no falta nada por pagar. Toca «\(Self.confirmTitle)» para terminar; no se cobra nada."
        )
    }

    /// El botón cuando ya no falta nada por pagar: la API confirma el registro sin cobrar.
    static let confirmTitle = "Confirmar registro"

    private func show(_ result: CardCheckout.Outcome, generation: Int) {
        switch result {
        case .paid(let registration):
            loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
            changes.record()
            dialog = .notice(
                title: "¡Listo!",
                message: registration.status == .confirmed
                    ? "Tu registro está confirmado."
                    : "Pagaste el anticipo. Lo demás se paga en la iglesia."
            )
        case .processing(let registration):
            loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
            changes.record()
        case .notPaid(let registration, let reason):
            loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
            if let message = RegistrationFlowViewModel.text(for: reason) {
                dialog = .notice(title: "No se pagó", message: message)
            }
        case .expired(let registration, let afterPaying):
            loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
            changes.record()
            switch (registration.status, afterPaying) {
            case (.cancelled, true):
                dialog = .notice(title: "Se canceló el registro", message: "Si el cobro entra, se te devuelve completo.")
            case (.cancelled, false):
                dialog = .notice(title: "Se canceló el registro", message: "Los lugares quedaron libres.")
            case (_, true):
                dialog = .notice(
                    title: "Venció el apartado",
                    message: "Si el cobro entra y todavía hay lugar, tu registro se confirma; si no, se te devuelve completo."
                )
            case (_, false):
                dialog = .notice(title: "Venció el apartado", message: "Los lugares quedaron libres. Puedes registrarte de nuevo.")
            }
        case .notPayable(let registration):
            // Ya no es un apartado (lista de espera, o un estado que esta versión no conoce): se muestra como está.
            loaded = (.loaded(RegistrationContent(registration, now: now())), generation)
            changes.record()
        case .sessionChanged:
            return
        }
    }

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
        case .checkedIn: return "Ya se marcó la entrada de este registro: ya no se puede cancelar."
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
    /// Lo pagado, «$250», si se ha pagado algo. La pantalla lo pone junto a «Pagado».
    public let paid: String?
    /// Lo que falta, «$250», si falta. La pantalla lo pone junto a «Por pagar».
    public let balance: String?
    /// «Paga antes del sábado 12 de diciembre, 6:00 p.m.», si es un apartado; si ya pasó la fecha y la API
    /// todavía no lo marca vencido, «Venció el plazo de pago (era el …)».
    public let payBy: String?
    /// «En efectivo en la iglesia».
    public let paymentMethod: String?
    /// Las reglas con que se hizo: cancelación, reembolsos, el apartado. Ninguna si ya se canceló o si la iglesia canceló
    /// el evento o la función: ya no aplican (lo que cancela la iglesia se devuelve completo).
    public let terms: [String]
    /// Por qué ya no está activo, si se canceló o si la iglesia canceló el evento o la función, y qué pasa con lo
    /// pagado: quién lo canceló, si la API lo dice (`cancellationReason`).
    public let statusNote: String?
    /// Para «Ver boletos».
    public let registration: MyRegistration
    /// El registro completo, para pagarlo.
    let details: RegistrationDetails
    /// Hasta cuándo se guardan los lugares mientras se paga con tarjeta.
    public let holdExpiresAt: Date?
    /// Boletos activos.
    public let ticketCount: Int
    /// Se puede pedir cancelar (la API decide si se puede).
    public let canCancel: Bool
    let amountPaid: Int

    init(_ details: RegistrationDetails, now: Date) {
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
        self.details = details
        // Lo que la iglesia canceló (el evento o la función) ya no se paga, aunque la API todavía no lo cancele: no se
        // dice cuánto falta, hasta cuándo se paga ni el reloj del apartado.
        let cancelledByChurch = details.summary.cancelledByChurch
        holdExpiresAt = details.status == .pendingPayment && !cancelledByChurch ? details.holdExpiresAt : nil
        badge = StatusBadge(details.summary)
        people = details.attendees.map {
            Person(id: $0.id, name: $0.name, amount: $0.amount == 0 ? "Sin costo" : Fmt.money($0.amount), isInactive: !$0.isActive)
        }
        total = details.total == 0 ? "Sin costo" : Fmt.money(details.total)
        amountPaid = details.amountPaid
        paid = details.amountPaid > 0 ? Fmt.money(details.amountPaid) : nil
        balance = details.balanceDue > 0 && !cancelledByChurch ? Fmt.money(details.balanceDue) : nil
        let pending = details.status == .pendingPayment
        payBy = pending && !cancelledByChurch ? details.payBy.map { date in
            date <= now
                ? "Venció el plazo de pago (era el \(Fmt.dayAndTimeInSentence(date)))"
                : "Paga antes del \(Fmt.dayAndTimeInSentence(date))"
        } : nil
        paymentMethod = details.paymentMethod.flatMap { method in
            switch method {
            case .cash: return "En efectivo en la iglesia"
            case .terminal: return "Con tarjeta en la iglesia"
            case .card: return "Con tarjeta en la app"
            case .unknown: return nil
            }
        }
        let endedByChurchOrCancelled = details.status == .cancelled || cancelledByChurch
        terms = endedByChurchOrCancelled ? [] : Self.terms(details.terms, pending: pending, paid: details.amountPaid > 0)
        statusNote = endedByChurchOrCancelled ? Self.cancelledNote(details) : nil
        // Con la función cancelada, los boletos ya no sirven aunque la API todavía no los anule.
        ticketCount = details.sessionCancelled ? 0 : details.summary.activeTickets.count
        canCancel = (details.status == .confirmed || pending) && !details.summary.cancelledByChurch
    }

    /// Lo que se dice de un registro cancelado, o de uno cuyo evento o función canceló la iglesia. Quién lo canceló lo dice
    /// la API (`cancellationReason`): la persona o su familia, el panel, o la iglesia al cancelar el evento o la función
    /// (lo que cancela la iglesia así se devuelve completo). Sin motivo (uno cancelado antes de que la API lo guardara, o
    /// uno que esta versión no conoce), un texto que es verdad en todos los casos y no dice que lo canceló la persona.
    static func cancelledNote(_ details: RegistrationDetails) -> String {
        let event = details.event
        guard details.status == .cancelled else {
            // Todavía no está cancelado: la iglesia canceló el evento o la función y la API lo cancela en segundos.
            return event.cancelled
                ? "La iglesia canceló el evento. Si tu registro seguía activo, lo que pagaste se te devuelve completo."
                : "La iglesia canceló la función de este registro: ya no se usa ni se paga. Lo que pagaste se te devuelve completo."
        }
        switch details.cancellationReason {
        case .user:
            return "Cancelaste este registro (tú o alguien de tu familia) y sus lugares quedaron libres."
        case .admin:
            return "La iglesia canceló este registro y sus lugares quedaron libres."
        case .eventCancelled:
            return "La iglesia canceló el evento y con él este registro. Lo que pagaste se te devuelve completo."
        case .sessionCancelled:
            return "La iglesia canceló la función y con ella este registro. Lo que pagaste se te devuelve completo."
        case .unknown, nil:
            return event.cancelled
                ? "La iglesia canceló el evento. Si tu registro seguía activo, lo que pagaste se te devuelve completo."
                : "Este registro se canceló y sus lugares quedaron libres. Si fue porque la iglesia canceló la función, lo que pagaste se te devuelve completo."
        }
    }

    /// El reloj del apartado de tarjeta: «Termina tu pago: quedan 12 min (hasta las 6:42 p.m.)», o que venció.
    /// `nil` si no hay apartado de tarjeta.
    public func holdText(at now: Date) -> String? {
        guard let holdExpiresAt else { return nil }
        guard let left = Fmt.timeLeft(until: holdExpiresAt, now: now) else {
            return "Venció el apartado: los lugares quedan libres."
        }
        return "Termina tu pago: \(left) (hasta las \(Fmt.time(holdExpiresAt)))."
    }

    /// Las reglas, como las aplica la API (`decide` y `decideCancellation`):
    /// - un apartado sin nada pagado se suelta cuando sea, sin reembolso;
    /// - si no, ya empezado el evento no se cancela, y si las reglas no dejan cancelar, solo la iglesia;
    /// - sin nada pagado, hasta que empieza el evento; con algo pagado, hasta el último escalón, con el
    ///   porcentaje del escalón.
    private static func terms(_ terms: RegistrationDetails.Terms, pending: Bool, paid: Bool) -> [String] {
        var lines: [String] = []
        let unpaidHold = pending && !paid
        if unpaidHold {
            lines.append("Mientras no pagues nada, puedes soltar tu apartado cuando quieras.")
        }
        if !terms.cancelByAttendee {
            lines.append(unpaidHold ? "Ya que pagues, solo la iglesia puede cancelarlo." : "Solo la iglesia puede cancelar este registro.")
        } else {
            for step in terms.cancellationSteps {
                let refund = step.refundPercent == 0 ? "sin reembolso" : "se devuelve el \(step.refundPercent) %"
                lines.append("Si cancelas \(Self.until(hoursBefore: step.untilHoursBefore)), \(refund).")
            }
            if !paid, !pending {
                lines.append("Mientras no hayas pagado nada, puedes cancelar hasta que empiece el evento.")
            } else if terms.cancellationSteps.isEmpty {
                lines.append(unpaidHold ? "Ya que pagues, solo la iglesia puede cancelarlo." : "Como ya pagaste, solo la iglesia puede cancelar este registro.")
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

    /// «hasta 7 días antes del evento», «hasta 3 horas antes del evento», «antes de que empiece el evento».
    private static func until(hoursBefore hours: Int) -> String {
        if hours <= 0 { return "antes de que empiece el evento" }
        let when = hours % 24 == 0
            ? (hours == 24 ? "1 día" : "\(hours / 24) días")
            : (hours == 1 ? "1 hora" : "\(hours) horas")
        return "hasta \(when) antes del evento"
    }
}
