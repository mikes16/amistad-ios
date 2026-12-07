import AmistadCore
import Foundation
import Observation

/// Registrarse a un evento, en una hoja: la función (si el evento tiene), quiénes van, el resumen con lo
/// que cuesta y cómo se paga, y la confirmación.
///
/// Precios, cupo y formas de pago los calcula la API (`registrationQuote`); al confirmar se manda el total
/// que vio la persona y, si cambió, la API lo dice (`priceChanged`) y se vuelve a cotizar. Cada respuesta de
/// la API tiene su texto. Lo que se paga con tarjeta pasa por `CardPayments` (paso 3b); sin él, se explica
/// que esta versión todavía no cobra con tarjeta.
@MainActor
@Observable
public final class RegistrationFlowViewModel {
    public enum Step: Hashable, Sendable {
        case session, people, summary, done
    }

    /// Algo que impidió registrarse, con lo que se puede hacer.
    public struct Problem: Equatable, Sendable {
        public enum Action: Equatable, Sendable {
            /// «Ver mi registro».
            case openRegistration(MyRegistration.ID)
            /// «Cambiar personas».
            case changePeople
        }

        public let message: String
        public let action: Action?
    }

    public private(set) var step: Step
    public let eventTitle: String

    // Función
    public let sessions: [SessionOption]
    public private(set) var sessionId: String?

    // Personas
    public private(set) var family: ViewState<[PersonOption]> = .loading
    /// Quiénes van, en el orden de la familia.
    public private(set) var selected: [String] = []
    /// Máximo de personas por registro; `nil` sin límite. La API puede corregirlo (`partyTooLarge`).
    public private(set) var maxPartySize: Int?

    // Resumen
    public private(set) var quote: ViewState<QuoteContent> = .loading
    public private(set) var payment: RegistrationPayment?
    public private(set) var isConfirming = false
    public private(set) var problem: Problem?
    /// La API dijo que ya no se puede (lleno, cerrado): confirmar otra vez no sirve.
    public private(set) var isBlocked = false

    // Listo
    public private(set) var result: DoneContent?

    private let event: Event
    private let repository: any RegistrationRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let cardPayments: (any CardPayments)?
    private let register: RegisterForEvent
    private let now: @Sendable () -> Date
    /// La sesión con la que se abrió el registro. Lo que llegue con otra se descarta.
    private let generation: Int
    /// La cotización en pantalla, y lo que se pidió para ella.
    private var current: (request: QuoteRequest, quote: RegistrationQuote)?

    /// - Parameters:
    ///   - cardPayments: el cobro con tarjeta (paso 3b); `nil` mientras la app no lo tenga.
    ///   - makeKey: cómo se crea cada llave de idempotencia; las pruebas las fijan.
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        event: Event,
        repository: any RegistrationRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        cardPayments: (any CardPayments)? = nil,
        makeKey: @escaping () -> UUID = { UUID() },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.event = event
        self.repository = repository
        self.session = session
        self.changes = changes
        self.cardPayments = cardPayments
        self.now = now
        register = RegisterForEvent(repository: repository, makeKey: makeKey)
        generation = session.generation
        eventTitle = event.card.title.localized
        maxPartySize = event.rules.registration.maxPartySize
        sessions = event.upcomingSessions(now: now()).map(SessionOption.init)
        step = event.sessions.isEmpty ? .people : .session
    }

    /// La sesión cambió (salió, o es otra cuenta) desde que se abrió: ya no se puede seguir aquí.
    public var sessionChanged: Bool {
        !session.isSignedIn || session.generation != generation
    }

    /// Hay a dónde regresar.
    public var canGoBack: Bool {
        switch step {
        case .session, .done: return false
        case .people: return !event.sessions.isEmpty
        case .summary: return !isConfirming
        }
    }

    public func back() {
        guard canGoBack else { return }
        problem = nil
        isBlocked = false
        switch step {
        case .people: step = .session
        case .summary: step = .people
        case .session, .done: break
        }
    }

    // MARK: - Función

    public func selectSession(_ id: String) {
        guard let option = sessions.first(where: { $0.id == id }), option.isAvailable else { return }
        sessionId = id
    }

    public var canContinueFromSession: Bool { sessionId != nil }

    public func continueFromSession() {
        guard step == .session, canContinueFromSession else { return }
        step = .people
    }

    // MARK: - Personas

    /// «Hasta 4 personas por registro».
    public var peopleNote: String? {
        maxPartySize.map { "Hasta \(Fmt.people($0)) por registro" }
    }

    public func loadFamily() async {
        family.startLoading()
        do {
            let members = try await repository.family()
            guard !sessionChanged else { return }
            let options = members.map(PersonOption.init)
            family = options.isEmpty ? .empty : .loaded(options)
            // Lo que ya había elegido se queda; la primera vez, voy yo.
            let ids = Set(options.map(\.id))
            selected = selected.filter(ids.contains)
            if selected.isEmpty, let me = options.first(where: \.isMe) {
                selected = [me.id]
            }
        } catch {
            guard !sessionChanged else { return }
            family.fail(with: error)
        }
    }

    public func isSelected(_ personId: String) -> Bool {
        selected.contains(personId)
    }

    /// Se puede elegir: ya está elegida o todavía cabe.
    public func canSelect(_ personId: String) -> Bool {
        isSelected(personId) || maxPartySize.map { selected.count < $0 } ?? true
    }

    public func toggle(_ personId: String) {
        guard let options = family.value, options.contains(where: { $0.id == personId }) else { return }
        if isSelected(personId) {
            selected.removeAll { $0 == personId }
        } else if canSelect(personId) {
            let chosen = Set(selected + [personId])
            selected = options.map(\.id).filter(chosen.contains)
        }
    }

    public var canContinueFromPeople: Bool {
        !selected.isEmpty && selected.count <= (maxPartySize ?? .max)
    }

    /// «Continuar»: al resumen, con la cotización.
    public func continueFromPeople() async {
        guard step == .people, canContinueFromPeople else { return }
        problem = nil
        isBlocked = false
        step = .summary
        await loadQuote()
    }

    // MARK: - Resumen

    /// Cotiza lo elegido. Lo que ya estaba elegido para pagar se queda si sigue siendo una opción.
    public func loadQuote() async {
        let request = QuoteRequest(eventId: event.id, sessionId: sessionId, personIds: selected)
        if current?.request != request {
            current = nil
            quote = .loading
        }
        quote.startLoading()
        do {
            let answer = try await repository.quote(request)
            guard !sessionChanged else { return }
            // Ya se eligió otra cosa mientras llegaba.
            guard request == QuoteRequest(eventId: event.id, sessionId: sessionId, personIds: selected) else { return }
            current = (request, answer)
            let options = answer.paymentOptions
            if payment.map({ !options.contains($0) || !isAvailable($0) }) ?? true {
                payment = options.first(where: isAvailable)
            }
            quote = .loaded(QuoteContent(answer, cardAvailable: cardPayments != nil))
        } catch {
            guard !sessionChanged else { return }
            quote.fail(with: error)
        }
    }

    public func selectPayment(_ payment: RegistrationPayment) {
        guard let options = current?.quote.paymentOptions, options.contains(payment), isAvailable(payment) else { return }
        self.payment = payment
    }

    /// El texto del botón: «Confirmar registro», «Apartar lugares», «Pagar $500».
    public var confirmTitle: String {
        guard let payment, let quote = current?.quote else { return "Confirmar registro" }
        switch payment {
        case .free: return "Confirmar registro"
        case .payLater: return "Apartar lugares"
        case .card: return "Pagar \(Fmt.money(quote.total ?? 0))"
        case .depositByCard: return "Pagar anticipo de \(Fmt.money(quote.deposit))"
        }
    }

    public var canConfirm: Bool {
        guard let quote = current?.quote, quote.total != nil, quote.open, let payment, isAvailable(payment) else {
            return false
        }
        return !isConfirming && !isBlocked && !sessionChanged
    }

    /// Confirma con el total que se ve. Si falla sin respuesta, confirmar otra vez repite la llave.
    public func confirm() async {
        guard canConfirm, let current, let total = current.quote.total, let payment else { return }
        let request = RegistrationRequest(quote: current.request, expectedTotal: total, payment: payment)
        isConfirming = true
        problem = nil
        do {
            let outcome: RegistrationOutcome
            if payment.needsCard, let cardPayments {
                outcome = try await cardPayments.registerAndPay(request)
            } else {
                outcome = try await register(request)
            }
            isConfirming = false
            guard !sessionChanged else { return }
            await handle(outcome)
        } catch {
            isConfirming = false
            guard !sessionChanged else { return }
            problem = Problem(message: "No pudimos confirmar tu registro. \(AppError(error).message)", action: nil)
        }
    }

    /// «Cambiar personas», desde un problema.
    public func changePeople() {
        problem = nil
        isBlocked = false
        step = .people
    }

    // MARK: - Privado

    private func isAvailable(_ payment: RegistrationPayment) -> Bool {
        !payment.needsCard || cardPayments != nil
    }

    private func handle(_ outcome: RegistrationOutcome) async {
        switch outcome {
        case .registered(let registration):
            changes.record()
            result = DoneContent(registration)
            step = .done
        case .alreadyRegistered(let registrationId):
            problem = Problem(
                message: "Alguien de los que elegiste ya está registrado a este evento.",
                action: registrationId.map { .openRegistration($0) }
            )
        case .eventFull(let waitlistAvailable):
            isBlocked = true
            problem = Problem(
                message: waitlistAvailable
                    ? "Ya no quedan lugares. El evento tiene lista de espera, pero todavía no puedes anotarte desde la app."
                    : "Ya no quedan lugares para este evento.",
                action: nil
            )
        case .notOpen(let opensAt, let closesAt, let message):
            isBlocked = true
            problem = Problem(message: notOpenText(opensAt: opensAt, closesAt: closesAt, message: message), action: nil)
        case .holdExpired:
            problem = Problem(message: "Se venció el lugar que tenías apartado. Vuelve a intentarlo.", action: nil)
        case .partyTooLarge(let max):
            maxPartySize = max
            problem = Problem(message: "Puedes registrar hasta \(Fmt.people(max)) a la vez.", action: .changePeople)
        case .paymentMethodNotAllowed:
            payment = nil
            problem = Problem(message: "El evento ya no acepta esa forma de pago. Revisa las opciones.", action: nil)
            await loadQuote()
        case .priceChanged(let newTotal):
            problem = Problem(
                message: "El precio cambió: ahora el total es \(Fmt.money(newTotal)). Revisa y confirma de nuevo.",
                action: nil
            )
            await loadQuote()
        }
    }

    private func notOpenText(opensAt: Date?, closesAt: Date?, message: String) -> String {
        if let opensAt, opensAt > now() {
            return "El registro abre el \(Fmt.dayAndTimeInSentence(opensAt))."
        }
        if let closesAt, closesAt <= now() {
            return "El registro cerró el \(Fmt.dayAndTimeInSentence(closesAt))."
        }
        return message.isEmpty ? "El registro no está abierto." : message
    }
}

/// Una función para elegir.
public struct SessionOption: Identifiable, Equatable, Sendable {
    public let id: String
    /// «Sábado 19 de diciembre, 6:00 p.m.»
    public let title: String
    /// El nombre de la función y la sala.
    public let subtitle: String?
    /// «Quedan 3 lugares», «Lleno».
    public let tag: String?
    /// Quedan lugares.
    public let isAvailable: Bool

    init(_ session: EventSession) {
        id = session.id
        title = Fmt.dayAndTime(session.startsAt)
        let parts = [session.title?.localized, session.room?.localized].compactMap { $0 }.filter { !$0.isEmpty }
        subtitle = parts.isEmpty ? nil : parts.joined(separator: " · ")
        switch session.availability {
        case .open:
            tag = nil
            isAvailable = true
        case .few(let count):
            tag = Fmt.placesLeft(count)
            isAvailable = true
        case .full:
            tag = "Lleno"
            isAvailable = false
        case .cancelled:
            tag = "Cancelada"
            isAvailable = false
        }
    }
}

/// Una persona de mi familia, para elegir quién va.
public struct PersonOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// «Tú», «Cónyuge», «Hijo o hija».
    public let detail: String?
    public let isMe: Bool

    init(_ member: FamilyMember) {
        id = member.personId
        name = member.name
        isMe = member.isMe
        if member.isMe {
            detail = "Tú"
        } else {
            switch member.relationship {
            case .spouse: detail = "Cónyuge"
            case .child: detail = "Hijo o hija"
            case .parent: detail = "Papá o mamá"
            case .sibling: detail = "Hermano o hermana"
            case .relative: detail = "Familiar"
            case .founder, .other, .unknown: detail = nil
            }
        }
    }
}

/// El resumen de la cotización.
public struct QuoteContent: Equatable, Sendable {
    public struct Line: Identifiable, Equatable, Sendable {
        public let id: Int
        public let name: String
        /// «Anticipado · 8 años».
        public let detail: String?
        /// «$250» o «Sin costo».
        public let amount: String
    }

    /// Una forma de pagar, con su texto.
    public struct PaymentOption: Identifiable, Equatable, Sendable {
        public let payment: RegistrationPayment
        public let title: String
        public let detail: String?
        /// Esta versión de la app la puede cobrar (las de tarjeta esperan al paso 3b).
        public let isAvailable: Bool

        public var id: RegistrationPayment { payment }
    }

    public let lines: [Line]
    /// «$500», «Sin costo»; `nil` sin precio vigente.
    public let total: String?
    /// «Quedan 8 lugares».
    public let places: String?
    public let options: [PaymentOption]
    /// Por qué no se puede confirmar, si no se puede: sin precio, cerrado o solo con tarjeta.
    public let notice: String?

    init(_ quote: RegistrationQuote, cardAvailable: Bool) {
        lines = quote.lines.enumerated().map { index, line in
            let parts = [line.tierLabel, line.age.map { $0 == 1 ? "1 año" : "\($0) años" }].compactMap { $0 }
            return Line(
                id: index,
                name: line.name,
                detail: parts.isEmpty ? nil : parts.joined(separator: " · "),
                amount: line.amount == 0 ? "Sin costo" : Fmt.money(line.amount)
            )
        }
        total = quote.total.map { $0 == 0 ? "Sin costo" : Fmt.money($0) }
        places = quote.placesLeft.map(Fmt.placesLeft)
        let payBy = quote.payBy.map { " antes del \(Fmt.dayAndTimeInSentence($0))" } ?? ""
        options = quote.paymentOptions.map { payment in
            switch payment {
            case .free:
                return PaymentOption(payment: payment, title: "Sin costo", detail: "Tu registro queda confirmado.", isAvailable: true)
            case .payLater(let method):
                return PaymentOption(
                    payment: payment,
                    title: method == .terminal ? "Pagar con tarjeta en la iglesia" : "Pagar en efectivo en la iglesia",
                    detail: "Apartas tus lugares y pagas\(payBy).",
                    isAvailable: true
                )
            case .card:
                return PaymentOption(
                    payment: payment,
                    title: "Pagar con tarjeta en la app",
                    detail: cardAvailable ? nil : "Todavía no disponible en esta versión de la app.",
                    isAvailable: cardAvailable
                )
            case .depositByCard(let method):
                let rest = method == .terminal ? "con tarjeta en la iglesia" : "en efectivo en la iglesia"
                return PaymentOption(
                    payment: payment,
                    title: "Apartar con un anticipo de \(Fmt.money(quote.deposit))",
                    detail: cardAvailable
                        ? "El anticipo se paga con tarjeta en la app y el resto \(rest)\(payBy)."
                        : "Todavía no disponible en esta versión de la app.",
                    isAvailable: cardAvailable
                )
            }
        }
        if quote.total == nil {
            notice = "Este evento todavía no tiene un precio para registrarse desde la app."
        } else if !quote.open {
            notice = "El registro no está abierto ahora."
        } else if !options.isEmpty, !options.contains(where: \.isAvailable) {
            notice = "Este evento se paga con tarjeta, y esta versión de la app todavía no cobra con tarjeta. "
                + "Puedes registrarte en la iglesia."
        } else {
            notice = nil
        }
    }
}

/// Lo que se muestra al terminar.
public struct DoneContent: Equatable, Sendable {
    public let registrationId: MyRegistration.ID
    /// «Tu registro está confirmado.» o lo que falta pagar y hasta cuándo.
    public let message: String
    public let people: [String]
    /// «$500», «Sin costo».
    public let total: String

    init(_ registration: RegistrationDetails) {
        registrationId = registration.id
        switch registration.status {
        case .pendingPayment:
            let payBy = registration.payBy.map { " antes del \(Fmt.dayAndTimeInSentence($0))" } ?? ""
            message = "Apartamos tus lugares. Paga \(Fmt.money(registration.balanceDue)) en la iglesia\(payBy)."
        case .waitlisted:
            message = "Quedaste en la lista de espera."
        default:
            message = "Tu registro está confirmado."
        }
        people = registration.attendees.filter(\.isActive).map(\.name)
        total = registration.total == 0 ? "Sin costo" : Fmt.money(registration.total)
    }
}
