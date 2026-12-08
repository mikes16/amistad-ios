import AmistadCore
import Foundation
import Observation

/// Vender en puerta (permiso Taquilla), en tres pasos: quiénes (nombre, fecha de nacimiento para el precio de niño y
/// celular opcional), la cotización (cada persona con su precio, el total, los lugares que quedan y las formas de pago
/// que acepta el evento) y el cobro (efectivo, o terminal con su folio).
///
/// **Solo con red.** Cobrar mueve dinero y lugares: sin red la pantalla lo dice y no se guarda nada «para después».
///
/// **Sin doble cobro.** La venta lleva su `Idempotency-Key` (`RetryKey`): se crea al mandarla, se repite mientras no
/// haya respuesta y se gasta cuando el servidor contesta. Si sale y no hay respuesta, la pantalla queda en «No supimos
/// si se cobró · Revisar»: no se puede cambiar nada (ni salir sin confirmar), y «Revisar» la manda otra vez igual y con
/// la misma llave; el servidor contesta lo que pasó la primera vez. El botón no se puede tocar dos veces.
///
/// La venta manda `expectedTotal` = el total cotizado: si cambió, `priceChanged` regresa a la cotización con el precio
/// nuevo a la vista. Cada rechazo tiene su texto y su salida. Al vender, el registro nuevo entra a la lista guardada
/// (sin esperar a la sincronización) y se ofrece marcar su entrada (por la cola del 7b). Sus códigos solo se ven aquí.
///
/// Sin el permiso (se quitó o venció a medio uso) la sección se cierra con el aviso. Lo que llega con otra sesión no se
/// muestra ni toca la lista.
@MainActor
@Observable
public final class BoxOfficeViewModel {
    public enum Step: Equatable, Sendable {
        /// Quiénes.
        case people
        /// Lo que costaría.
        case quote
        /// Cómo pagan.
        case charge
        /// Vendido.
        case sold
    }

    /// Una persona como se escribe en la pantalla.
    public struct PersonDraft: Identifiable, Equatable, Sendable {
        public let id: Int
        public var name = ""
        /// Se dio la fecha de nacimiento (para el precio de niño).
        public var hasBirthDate = false
        public var birthDate = Date()
        public var phone = ""
    }

    public let eventId: String
    public private(set) var step: Step = .people
    public var people: [PersonDraft]
    /// La función que se vende, si el evento tiene funciones hoy.
    public var sessionId: String?
    public var method: PaymentMethod = .cash
    /// El folio de la terminal.
    public var reference = ""
    /// Las funciones de hoy que puedo vender.
    public private(set) var sessionOptions: [StaffSession] = []
    /// El evento tiene funciones hoy: hay que elegir una.
    public private(set) var needsSession = false
    public private(set) var isLoading = false
    public private(set) var isQuoting = false
    public private(set) var isSending = false
    public private(set) var quote: BoxOfficeQuote?
    public private(set) var sale: BoxOfficeSale?
    /// Lo que hay que decir arriba: sin red, una falla, un rechazo.
    public private(set) var problem: String?
    /// El total cambió al cobrar: el de antes, para decirlo junto al nuevo.
    public private(set) var previousTotalCents: Int?
    /// Lo que la API no aceptó, por dato: `name.<i>`, `birthDate.<i>`, `phone.<i>`, `reference`.
    public private(set) var fieldErrors: [String: String] = [:]
    /// El último cobro salió y no hubo respuesta: «No supimos si se cobró · Revisar».
    public private(set) var unknownOutcome = false
    /// Las funciones y días de hoy no se pudieron traer (sin red o falla).
    public private(set) var loadFailed = false

    /// Lo que se manda en un cobro: con los mismos datos, la misma llave.
    private struct SaleAttempt: Equatable {
        let request: BoxOfficeRequest
        let expectedTotalCents: Int
        let payment: DoorPaymentInput
    }

    private var keys: RetryKey<SaleAttempt>
    /// El cobro que salió sin respuesta: «Revisar» lo repite igual.
    private var lastAttempt: SaleAttempt?
    private var loadedGeneration: Int?
    private var nextPersonId = 1
    private let repository: any StaffRepository & BoxOfficeRepository
    private let rosters: OfflineRosters
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - profile: mis permisos (de la entrada).
    ///   - isOnline: si hay red ahora.
    ///   - makeKey: la llave de cada venta; las pruebas la fijan.
    public init(
        eventId: String,
        repository: any StaffRepository & BoxOfficeRepository,
        rosters: OfflineRosters,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        isOnline: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() },
        makeKey: @escaping () -> UUID = { UUID() }
    ) {
        self.eventId = eventId
        self.repository = repository
        self.rosters = rosters
        self.session = session
        self.profile = profile
        self.isOnline = isOnline
        self.now = now
        keys = RetryKey(makeKey: makeKey)
        people = [PersonDraft(id: 0)]
    }

    // MARK: - Lo que se muestra

    private var event: StaffEvent? { profile()?.event(eventId) }

    public var title: String { event?.title.localized ?? "Taquilla" }

    /// Tengo Taquilla vigente en el evento.
    public var hasPermission: Bool { !(event?.grants(.boxOffice, at: now()).isEmpty ?? true) }

    /// Sin permiso, el aviso (con lo que hay que hacer si un cobro quedó sin respuesta). `nil` con permiso.
    public var closedNotice: String? {
        guard !hasPermission || !session.isSignedIn else { return nil }
        return unknownOutcome ? BoxOfficeText.noPermissionWithUnknown : BoxOfficeText.noPermission
    }

    /// Lo que alcanza mi Taquilla: «Todo el evento», o las funciones y días.
    public var scope: String {
        let grants = event?.grants(.boxOffice, at: now()) ?? []
        if grants.contains(where: \.isEventWide) { return "Todo el evento" }
        let names = grants.map { grant -> String in
            if let sessionId = grant.sessionId {
                return sessionOptions.first { $0.id == sessionId }.map(StaffText.session) ?? "Una función del evento"
            }
            return "Un día del evento"
        }
        return Array(Set(names)).sorted().joined(separator: " · ")
    }

    /// Se puede ir hacia atrás o salir: no con un cobro en camino ni sin respuesta.
    public var canLeave: Bool { !isSending && !unknownOutcome }

    /// Las formas de pago que acepta el evento en puerta (de la cotización).
    public var methodOptions: [PaymentMethod] {
        (quote?.methods ?? []).filter { $0 == .cash || $0 == .terminal }
    }

    /// Se puede pedir la cotización: cada persona con nombre y, si hace falta, la función.
    public var canQuote: Bool {
        !isQuoting && !people.isEmpty && people.allSatisfy { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            && (!needsSession || sessionId != nil)
    }

    /// «Quedan 12 lugares».
    public var placesLeft: String? { quote?.placesLeft.map(Fmt.placesLeft) }

    /// Lo que pide el botón del cobro.
    public var chargeTitle: String { BoxOfficeText.chargeButton(quote?.totalCents ?? 0) }

    // MARK: - Cargar

    /// Las funciones de hoy (la fecha de la iglesia) que puedo vender. Sin red, se dice.
    public func open() async {
        guard session.isSignedIn, loadedGeneration != session.generation, !isLoading else { return }
        let generation = session.generation
        isLoading = true
        defer { isLoading = false }
        do {
            let today = try await repository.assignments(on: CalendarDay(now())).first { $0.id == eventId }
            guard session.generation == generation else { return }
            loadedGeneration = generation
            loadFailed = false
            let date = now()
            let sessions = today?.sessions ?? []
            needsSession = !sessions.isEmpty
            sessionOptions = sessions.filter { session in
                !session.cancelled && Self.stillSells(session, at: date)
                    && (event?.allows(.boxOffice, sessionId: session.id, dayId: session.dayId, at: date) ?? false)
            }
            if sessionOptions.count == 1 { sessionId = sessionOptions[0].id }
            problem = needsSession && sessionOptions.isEmpty ? "Hoy no queda ninguna función de este evento que puedas vender." : nil
        } catch {
            guard session.generation == generation else { return }
            loadFailed = true
            problem = isOnline() ? StaffText.failure(AppError(error), doing: "traer las funciones de hoy") : BoxOfficeText.offline
        }
    }

    /// Una función todavía vende en puerta: hasta que termina (o, sin hora de fin, hasta que acaba su día).
    static func stillSells(_ session: StaffSession, at date: Date) -> Bool {
        if let end = session.endsAt { return date < end }
        let day = CalendarDay(session.startsAt)
        guard let start = day.date, let next = ChurchTime.calendar.date(byAdding: .day, value: 1, to: start) else { return true }
        return date < ChurchTime.calendar.startOfDay(for: next)
    }

    // MARK: - Quiénes

    public func addPerson() {
        guard canEdit else { return }
        people.append(PersonDraft(id: nextPersonId))
        nextPersonId += 1
    }

    public func removePerson(_ id: Int) {
        guard canEdit, people.count > 1 else { return }
        people.removeAll { $0.id == id }
        fieldErrors = [:]
    }

    /// Se puede cambiar lo escrito: no con un cobro en camino ni sin respuesta.
    public var canEdit: Bool { canLeave }

    /// «Ver precio»: lo que costaría ahora, sin cobrar ni apartar lugar.
    public func requestQuote() async {
        guard canEdit, canQuote, hasPermission else { return }
        guard isOnline() else {
            problem = BoxOfficeText.offline
            return
        }
        await askQuote(expected: nil)
    }

    /// Pide la cotización y, si llega, pasa a verla.
    private func askQuote(expected: Int?) async {
        let generation = session.generation
        let request = currentRequest()
        isQuoting = true
        defer { isQuoting = false }
        do {
            let outcome = try await repository.quote(request, expectedTotalCents: expected)
            guard session.generation == generation else { return }
            fieldErrors = [:]
            switch outcome {
            case .quote(let quote):
                self.quote = quote
                problem = nil
                if !quote.methods.contains(method) { method = quote.methods.first { $0 == .cash || $0 == .terminal } ?? .cash }
                step = .quote
            case .refused(let refusal):
                quote = nil
                problem = BoxOfficeText.refusal(refusal)
                step = .people
            }
        } catch {
            guard session.generation == generation else { return }
            apply(error, during: "traer el precio")
        }
    }

    /// Volver a quiénes (cambiar las personas o la función).
    public func editPeople() {
        guard canEdit else { return }
        step = .people
        quote = nil
        previousTotalCents = nil
        problem = nil
    }

    // MARK: - Cobrar

    /// Pasar al cobro con la cotización a la vista.
    public func startCharge() {
        guard canEdit, quote != nil, step == .quote else { return }
        step = .charge
        problem = nil
    }

    /// Volver a ver la cotización (antes de cobrar).
    public func backToQuote() {
        guard canEdit, step == .charge else { return }
        step = .quote
    }

    /// «Cobrar $700»: manda la venta con su llave. Con terminal, pide el folio antes.
    public func charge() async {
        guard canEdit, step == .charge, let quote, hasPermission, session.isSignedIn else { return }
        let total = quote.totalCents
        let reference = reference.trimmingCharacters(in: .whitespaces)
        if total > 0, method == .terminal, reference.isEmpty {
            fieldErrors = ["reference": BoxOfficeText.referenceMissing]
            return
        }
        guard isOnline() else {
            problem = BoxOfficeText.offline
            return
        }
        let attempt = SaleAttempt(
            request: currentRequest(),
            expectedTotalCents: total,
            payment: DoorPaymentInput(method: total > 0 ? method : .cash, reference: total > 0 && method == .terminal ? reference : nil)
        )
        await send(attempt)
    }

    /// «Revisar»: el cobro sin respuesta, igual y con la misma llave. El servidor contesta lo que pasó.
    public func review() async {
        guard unknownOutcome, !isSending, let lastAttempt, session.isSignedIn else { return }
        await send(lastAttempt)
    }

    /// «Salir sin revisar», ya confirmado: se olvida el cobro sin respuesta (la llave también). Quien sale debe revisar
    /// en Totales antes de cobrar otra vez.
    public func abandonUnknown() {
        guard unknownOutcome, !isSending else { return }
        unknownOutcome = false
        lastAttempt = nil
        startOver()
    }

    /// «Vender a otra persona».
    public func startOver() {
        guard canEdit else { return }
        step = .people
        people = [PersonDraft(id: nextPersonId)]
        nextPersonId += 1
        quote = nil
        sale = nil
        reference = ""
        problem = nil
        previousTotalCents = nil
        fieldErrors = [:]
    }

    private func send(_ attempt: SaleAttempt) async {
        guard !isSending else { return }
        let generation = session.generation
        let key = keys.key(for: attempt)
        isSending = true
        lastAttempt = attempt
        defer { isSending = false }
        do {
            let outcome = try await repository.sell(
                attempt.request, expectedTotalCents: attempt.expectedTotalCents, payment: attempt.payment, idempotencyKey: key
            )
            keys.answered(attempt)
            lastAttempt = nil
            guard session.generation == generation else { return }
            unknownOutcome = false
            fieldErrors = [:]
            switch outcome {
            case .sold(let sale):
                await rosters.insert(sale.registration, eventId: eventId)
                guard session.generation == generation else { return }
                self.sale = sale
                problem = nil
                step = .sold
            case .refused(.priceChanged(let newTotal)):
                previousTotalCents = attempt.expectedTotalCents
                problem = BoxOfficeText.refusal(.priceChanged(newTotalCents: newTotal))
                await askQuote(expected: nil)
                if step == .quote { problem = BoxOfficeText.refusal(.priceChanged(newTotalCents: newTotal)) }
            case .refused(let refusal):
                problem = BoxOfficeText.refusal(refusal)
                switch refusal {
                case .alreadyRegistered, .partyTooLarge: step = .people
                case .paymentMethodNotAllowed: step = .charge
                case .eventFull, .notOpen, .priceChanged: step = .quote
                }
            }
        } catch {
            if ChargeError.isAnswer(error) {
                keys.answered(attempt)
                lastAttempt = nil
                guard session.generation == generation else { return }
                unknownOutcome = false
                apply(error, during: "cobrar")
            } else {
                // Salió y no hubo respuesta: no se sabe si se cobró. Nada cambia hasta revisar con la misma llave.
                guard session.generation == generation else { return }
                unknownOutcome = true
                problem = BoxOfficeText.unknown
            }
        }
    }

    /// Un error con respuesta: los datos que la API no aceptó junto a su dato; lo demás, arriba.
    private func apply(_ error: any Error, during what: String) {
        if let rejected = error as? StaffRejected {
            fieldErrors = Self.fields(rejected.fields)
            if fieldErrors.keys.contains(where: { $0 != "reference" }) {
                step = .people
                quote = nil
            }
            problem = fieldErrors.isEmpty ? rejected.message : nil
            return
        }
        let appError = AppError(error)
        problem = appError.reason == .offline ? BoxOfficeText.offline : StaffText.failure(appError, doing: what)
    }

    /// Los datos que marca la API (`input.attendees.1.name`, `input.payment.reference`) como los nombra la pantalla
    /// (`name.1`, `reference`).
    static func fields(_ fields: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        for (field, message) in fields {
            let parts = field.split(separator: ".").map(String.init)
            if field == "input.payment.reference" || field == "input.reference" {
                result["reference"] = message
            } else if parts.count == 4, parts[1] == "attendees", let index = Int(parts[2]) {
                result["\(parts[3]).\(index)"] = message
            } else if field == "input.sessionId" {
                result["sessionId"] = message
            } else {
                result["general"] = message
            }
        }
        return result
    }

    private func currentRequest() -> BoxOfficeRequest {
        BoxOfficeRequest(
            eventId: eventId,
            sessionId: needsSession ? sessionId : nil,
            people: people.map { person in
                let phone = person.phone.trimmingCharacters(in: .whitespaces)
                return WalkIn(
                    name: person.name.trimmingCharacters(in: .whitespaces),
                    birthDate: person.hasBirthDate ? CalendarDay(person.birthDate) : nil,
                    phone: phone.isEmpty ? nil : phone
                )
            }
        )
    }
}
