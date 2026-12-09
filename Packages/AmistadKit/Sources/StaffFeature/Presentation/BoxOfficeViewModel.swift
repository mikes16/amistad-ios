import AmistadCore
import Foundation
import Observation

/// Vender en puerta (permiso Taquilla), en tres pasos: quiénes (nombre, celular opcional y, solo si el cajero la pone,
/// la fecha de nacimiento para el precio de niño), la cotización (cada persona con su precio, el total, los lugares
/// que quedan y las formas de pago que acepta el evento) y el cobro (efectivo, o terminal con su folio).
///
/// **Solo con red.** Cobrar mueve dinero y lugares: sin red la pantalla lo dice y no se guarda nada «para después».
///
/// **Sin doble cobro.** La venta sale por `PendingCharges`: se escribe en el teléfono con su `Idempotency-Key` antes de
/// mandarla y se borra con la respuesta. Si sale y no hay respuesta, queda guardada: mientras exista, en este evento
/// no se vende ni se cobra nada más (desde ninguna pantalla, tampoco después de reiniciar), y la taquilla abre en «Hay
/// un cobro sin confirmar · Revisar». «Revisar» la manda otra vez igual y con la misma llave; el servidor contesta lo
/// que pasó la primera vez (la llave queda con la venta para siempre). Salir de la pantalla no la olvida. Si el servidor
/// tiene con esa llave otro cobro, queda «No se pudo confirmar», con los datos para revisarlo en el panel, y solo sale
/// con un descarte confirmado. El botón no se puede tocar dos veces.
///
/// La venta manda `expectedTotal` = el total cotizado: si cambió, `priceChanged` regresa a la cotización (sin total
/// hasta que llegue el nuevo). Cada rechazo tiene su texto y su salida; lo que la API no acepta se dice junto a su
/// dato y, si ese dato no está a la vista, arriba. Al vender, el registro nuevo entra a la lista guardada (sin esperar a
/// la sincronización) y se ofrece marcar su entrada (por la cola del 7b). Sus códigos solo se ven aquí.
///
/// **Funciones.** El evento entero en una consulta (`staffEvent`): las funciones de hoy que todavía venden y que mi
/// Taquilla alcanza; si hoy no hay ninguna, las próximas (el servidor vende hoy la función de mañana). Con él llegan las
/// formas de pago y los precios en puerta. Si no se pudieron traer, «Reintentar».
///
/// **Una venta igual a otra reciente** (`similarRecentSale`) se avisa al venderla, con la hora y el total de la otra:
/// no bloquea ni deshace nada.
///
/// Sin el permiso (se quitó o venció a medio uso) la sección se cierra con el aviso; un cobro sin confirmar se sigue
/// viendo y se puede revisar (el servidor contesta lo de la primera vez), y siempre hay salida. Lo que llega con otra
/// sesión no se muestra ni toca la lista.
@MainActor
@Observable
public final class BoxOfficeViewModel {
    public enum Step: Equatable, Sendable {
        /// Quiénes.
        case people
        /// Lo que costaría (sin total mientras no llegue: después de un `priceChanged`).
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
        /// La fecha de nacimiento, solo si el cajero la puso (para el precio de niño). Sin ella, precio de adulto.
        public var birthDate: CalendarDay?
        public var phone = ""

        public init(id: Int, name: String = "", birthDate: CalendarDay? = nil, phone: String = "") {
            self.id = id
            self.name = name
            self.birthDate = birthDate
            self.phone = phone
        }
    }

    public let eventId: String
    public private(set) var step: Step = .people
    public var people: [PersonDraft]
    /// La función que se vende, si el evento tiene funciones.
    public var sessionId: String?
    public var method: PaymentMethod = .cash
    /// El folio de la terminal.
    public var reference = ""
    /// Las funciones que se conocen del evento (de ayer a hoy + 12), para nombrarlas y para la lista.
    public private(set) var sessions: [StaffSession] = []
    /// Las funciones que puedo vender: las de hoy o, si hoy no hay, las próximas.
    public private(set) var sessionOptions: [StaffSession] = []
    /// El evento tiene funciones: hay que elegir una.
    public private(set) var needsSession = false
    public private(set) var isLoading = false
    public private(set) var isQuoting = false
    public private(set) var isSending = false
    public private(set) var quote: BoxOfficeQuote?
    public private(set) var sale: BoxOfficeSale?
    /// Lo que hay que decir arriba: sin red, una falla, un rechazo, un dato que no está a la vista.
    public private(set) var problem: String?
    /// Se resolvió un cobro sin confirmar que no era una venta de esta pantalla (un pago de un registro).
    public private(set) var notice: String?
    /// El total cambió al cobrar: el de antes, para decirlo junto al nuevo.
    public private(set) var previousTotalCents: Int?
    /// Lo que la API no aceptó, por dato: `name.<i>`, `birthDate.<i>`, `phone.<i>`, `reference`, `sessionId`, `general`.
    public private(set) var fieldErrors: [String: String] = [:]
    /// Las funciones no se pudieron traer (sin red o falla): «Reintentar».
    public private(set) var loadFailed = false
    /// «Revisar» tampoco tuvo respuesta: se dice, con la hora del último intento.
    public private(set) var pendingProblem: String?
    /// Las formas de pago que el evento acepta en puerta (`staffEvent`), antes de cotizar.
    public private(set) var doorMethods: [PaymentMethod] = []
    /// Los precios de taquilla vigentes (`staffEvent`), antes de cotizar.
    public private(set) var doorPrices: [DoorPrice] = []
    /// A nombre de quién quedó la venta igual que se avisa (de la lista guardada), si se sabe.
    public private(set) var similarContact: String?

    private var loadedGeneration: Int?
    private var nextPersonId = 1
    private let repository: any StaffRepository & BoxOfficeRepository
    private let charges: PendingCharges
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - charges: los cobros sin confirmar (compartidos con las demás pantallas que cobran).
    ///   - profile: mis permisos (de la entrada).
    ///   - isOnline: si hay red ahora.
    public init(
        eventId: String,
        repository: any StaffRepository & BoxOfficeRepository,
        charges: PendingCharges,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        isOnline: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.eventId = eventId
        self.repository = repository
        self.charges = charges
        self.session = session
        self.profile = profile
        self.isOnline = isOnline
        self.now = now
        people = [PersonDraft(id: 0)]
    }

    // MARK: - Lo que se muestra

    private var event: StaffEvent? { profile()?.event(eventId) }

    public var title: String { event?.title.localized ?? "Taquilla" }

    /// Tengo Taquilla vigente en el evento.
    public var hasPermission: Bool { !(event?.cancelled ?? false) && !(event?.grants(.boxOffice, at: now()).isEmpty ?? true) }

    /// Sin permiso (o sin sesión), o con el evento cancelado, el aviso; `nil` con permiso.
    public var closedNotice: String? {
        guard !hasPermission || !session.isSignedIn else { return nil }
        return event?.cancelled == true ? BoxOfficeText.eventCancelled : BoxOfficeText.noPermission
    }

    /// El cobro sin confirmar de este evento, si hay (de esta pantalla o de cualquier otra).
    public var pending: PendingCharges.State? { charges.state(eventId: eventId) }

    /// Se está mandando (o revisando) un cobro de este evento.
    public var isCharging: Bool { isSending || charges.isSending(eventId: eventId) }

    /// Lo que alcanza mi Taquilla: «Todo el evento», o las funciones y días.
    public var scope: String {
        let grants = event?.grants(.boxOffice, at: now()) ?? []
        if grants.contains(where: \.isEventWide) { return "Todo el evento" }
        let names = grants.map { grant -> String in
            if let sessionId = grant.sessionId {
                return sessions.first { $0.id == sessionId }.map(StaffText.session) ?? "Una función del evento"
            }
            return "Un día del evento"
        }
        return Array(Set(names)).sorted().joined(separator: " · ")
    }

    /// Se puede ir hacia atrás o salir: siempre, menos con un cobro en camino (un cobro sin confirmar se queda guardado).
    public var canLeave: Bool { !isCharging }

    /// Se puede cambiar lo escrito y cobrar: no con un cobro en camino ni con uno sin confirmar en el evento.
    public var canEdit: Bool { !isCharging && pending == nil }

    /// Las formas de pago que acepta el evento en puerta (de la cotización; antes, de `staffEvent`).
    public var methodOptions: [PaymentMethod] {
        (quote?.methods ?? doorMethods).filter { $0 == .cash || $0 == .terminal }
    }

    /// Los precios en puerta antes de cotizar: «General $350 · Niños, de 3 a 12 años: $150». `nil` si no se saben.
    public var pricesNote: String? {
        guard !doorPrices.isEmpty else { return nil }
        return doorPrices.map { price in
            var ages = ""
            switch (price.ageMin, price.ageMax) {
            case let (min?, max?): ages = ", de \(min) a \(max) años"
            case let (nil, max?): ages = ", hasta \(max) años"
            case let (min?, nil): ages = ", desde \(min) años"
            case (nil, nil): break
            }
            return "\(price.label.localized)\(ages): \(Fmt.money(price.amountCents))"
        }.joined(separator: " · ")
    }

    /// Lo que se avisa junto a la venta hecha: sin boletos porque mi Taquilla ya no cubre ese registro (`limited`), o
    /// que hace poco se vendió algo igual.
    public var soldNotices: [String] {
        guard let sale else { return [] }
        var notices: [String] = []
        if sale.limited { notices.append(BoxOfficeText.limited) }
        // Con el estado de hoy (una venta sin confirmar que se revisó): se canceló después.
        if RosterRegistration.isGone(sale.registration.status) { notices.append(BoxOfficeText.cancelledAfterward) }
        if let similar = sale.similarRecentSale { notices.append(BoxOfficeText.similarSale(similar)) }
        return notices
    }

    /// A nombre de quién quedó la venta igual, como dato junto al aviso: «La otra quedó a nombre de Karla Ibarra».
    public var similarSaleOwner: String? {
        guard sale?.similarRecentSale != nil, let similarContact else { return nil }
        return "La otra quedó a nombre de \(similarContact)."
    }

    /// Se ofrece marcar la entrada de la venta: no si mi Taquilla ya no cubre ese registro (no llegan sus personas) ni si
    /// se canceló después.
    public var canAdmitSale: Bool { sale.map { !$0.limited && !RosterRegistration.isGone($0.registration.status) } ?? false }

    /// Se puede pedir la cotización: cada persona con nombre y, si hace falta, la función.
    public var canQuote: Bool {
        canEdit && !isQuoting && !people.isEmpty && people.allSatisfy { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            && (!needsSession || sessionId != nil)
    }

    /// «Quedan 12 lugares».
    public var placesLeft: String? { quote?.placesLeft.map(Fmt.placesLeft) }

    /// Lo que pide el botón del cobro.
    public var chargeTitle: String { BoxOfficeText.chargeButton(quote?.totalCents ?? 0) }

    /// La función a la vista no se puede elegir: hay funciones, pero ninguna que pueda vender.
    public var noSessionToSell: Bool { needsSession && sessionOptions.isEmpty && !isLoading && !loadFailed }

    // MARK: - Cargar

    /// El cobro sin confirmar del evento (si hay) y las funciones que puedo vender. Sin red, se dice y se puede
    /// reintentar (`open` otra vez).
    public func open() async {
        await charges.load(eventId: eventId)
        guard session.isSignedIn, loadedGeneration != session.generation, !isLoading else { return }
        let generation = session.generation
        isLoading = true
        defer { isLoading = false }
        let date = now()
        let today = CalendarDay(date)
        do {
            let loaded = try await repository.event(id: eventId)
            guard session.generation == generation else { return }
            doorMethods = loaded.doorMethods
            doorPrices = loaded.doorPrices
            // Las de hoy que venden; si hoy no hay, las próximas.
            let todays = loaded.sessions.filter { CalendarDay($0.startsAt) == today }
            let known = sellable(todays, at: date).isEmpty ? loaded.sessions : todays
            loadedGeneration = generation
            if loadFailed { problem = nil }
            loadFailed = false
            sessions = known.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
            needsSession = needsSession || !known.isEmpty
            sessionOptions = sellable(sessions, at: date)
            if sessionOptions.count == 1 { sessionId = sessionOptions[0].id }
        } catch {
            guard session.generation == generation else { return }
            loadFailed = true
            problem = isOnline() ? StaffText.failure(AppError(error), doing: "traer las funciones del evento") : BoxOfficeText.offline
        }
    }

    /// Las funciones que se pueden vender ahora: no canceladas, que todavía venden y que mi Taquilla alcanza.
    private func sellable(_ sessions: [StaffSession], at date: Date) -> [StaffSession] {
        sessions.filter { session in
            !session.cancelled && Self.stillSells(session, at: date)
                && (event?.allows(.boxOffice, sessionId: session.id, dayId: session.dayId, at: date) ?? false)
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

    /// Cambia a una persona por su identidad (no por su lugar en la lista: quitar a otra no la mueve).
    public func update(_ id: Int, _ change: (inout PersonDraft) -> Void) {
        guard canEdit, let index = people.firstIndex(where: { $0.id == id }) else { return }
        change(&people[index])
    }

    /// Una persona por su identidad.
    public func person(_ id: Int) -> PersonDraft? {
        people.first { $0.id == id }
    }

    /// «Ver precio»: lo que costaría ahora, sin cobrar ni apartar lugar.
    public func requestQuote() async {
        guard canQuote, hasPermission else { return }
        // El celular, con la regla única de la API (`PhoneNumber`): uno que no la cumple no se manda.
        let badPhones = people.indices.filter { index in
            let phone = PhoneNumber.trimmed(people[index].phone)
            return !phone.isEmpty && !PhoneNumber.isValid(phone)
        }
        guard badPhones.isEmpty else {
            fieldErrors = Dictionary(uniqueKeysWithValues: badPhones.map { ("phone.\($0)", PhoneNumber.problem) })
            return
        }
        guard isOnline() else {
            problem = BoxOfficeText.offline
            return
        }
        notice = nil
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

    /// «Cobrar $700»: guarda la venta con una llave nueva y la manda. Con terminal, pide el folio antes.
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
        let content = PendingCharge.Content.sale(
            currentRequest(),
            expectedTotalCents: total,
            payment: DoorPaymentInput(method: total > 0 ? method : .cash, reference: total > 0 && method == .terminal ? reference : nil)
        )
        notice = nil
        isSending = true
        defer { isSending = false }
        let outcome = await charges.start(content, eventId: eventId)
        await show(outcome, of: content)
    }

    /// «Revisar»: el cobro sin confirmar del evento, igual y con la misma llave. El servidor contesta lo que pasó.
    public func review() async {
        guard !isCharging, case .unconfirmed(let charge) = pending else { return }
        isSending = true
        defer { isSending = false }
        pendingProblem = nil
        let outcome = await charges.review(eventId: eventId)
        if case .unknown = outcome, case .unconfirmed(let still) = pending {
            pendingProblem = BoxOfficeText.noAnswerAgain(still.lastSentAt)
        }
        await show(outcome, of: charge.content)
    }

    /// «Volver a intentar» leer el cobro guardado que no se pudo leer.
    public func retryRead() async {
        await charges.load(eventId: eventId)
    }

    /// «Descartar», ya confirmado: un cobro que no se puede confirmar, después de revisarlo en el panel.
    public func discardPending() async {
        guard !isCharging, case .cannotConfirm = pending else { return }
        await charges.discard(eventId: eventId)
        problem = nil
    }

    /// «Vender a otra persona».
    public func startOver() {
        guard canEdit else { return }
        startFresh()
    }

    private func startFresh() {
        step = .people
        people = [PersonDraft(id: nextPersonId)]
        nextPersonId += 1
        quote = nil
        sale = nil
        similarContact = nil
        reference = ""
        problem = nil
        notice = nil
        previousTotalCents = nil
        fieldErrors = [:]
    }

    /// Lo que contestó el servidor a un cobro (el de esta pantalla, o el sin confirmar que se revisó).
    private func show(_ outcome: PendingCharges.Outcome, of content: PendingCharge.Content) async {
        guard case .sale(let request, let expected, let payment) = content else {
            // Un pago de un registro que estaba sin confirmar: se dice cómo terminó y la taquilla sigue.
            if let resolved = BoxOfficeText.resolved(outcome) {
                notice = resolved
                problem = nil
            }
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
        case .sold(let sale):
            pendingProblem = nil
            restore(request, payment)
            self.sale = sale
            similarContact = nil
            problem = nil
            fieldErrors = [:]
            step = .sold
            if let similar = sale.similarRecentSale {
                let contact = await charges.listed(registrationId: similar.registrationId, eventId: eventId)?.contactName
                if self.sale == sale, let contact, !contact.isEmpty { similarContact = contact }
            }
        case .charged:
            // Cobró, y mi Taquilla ya no cubre ese registro: no hay boletos que mostrar.
            pendingProblem = nil
            startFresh()
            notice = BoxOfficeText.limited
        case .notCharged:
            pendingProblem = nil
            restore(request, payment)
            fieldErrors = [:]
            problem = BoxOfficeText.notCharged
        case .saleRefused(.priceChanged(let newTotal)):
            restore(request, payment)
            fieldErrors = [:]
            previousTotalCents = expected
            // Sin total hasta que llegue el nuevo: nunca «Cobrar» con el de antes.
            quote = nil
            step = .quote
            let changed = BoxOfficeText.refusal(.priceChanged(newTotalCents: newTotal))
            problem = changed
            await askQuote(expected: nil)
            if quote != nil { problem = changed }
        case .saleRefused(let refusal):
            restore(request, payment)
            fieldErrors = [:]
            problem = BoxOfficeText.refusal(refusal)
            switch refusal {
            case .alreadyRegistered, .partyTooLarge: step = .people
            case .paymentMethodNotAllowed: step = quote == nil ? .people : .charge
            case .eventFull, .notOpen, .priceChanged: step = quote == nil ? .people : .quote
            }
        case .rejected(let error):
            restore(request, payment)
            apply(error, during: "cobrar")
            if !(error is StaffRejected) { problem = BoxOfficeText.notCharged(AppError(error)) }
        case .recorded, .paymentRefused:
            return
        }
    }

    /// La venta que se resolvió, otra vez en la pantalla si no es la que está escrita (se revisó después de salir o de
    /// reiniciar): para corregirla o volver a cotizarla.
    private func restore(_ request: BoxOfficeRequest, _ payment: DoorPaymentInput) {
        guard currentRequest() != request else { return }
        people = request.people.map { person in
            defer { nextPersonId += 1 }
            return PersonDraft(id: nextPersonId, name: person.name, birthDate: person.birthDate, phone: person.phone ?? "")
        }
        sessionId = request.sessionId
        if request.sessionId != nil { needsSession = true }
        method = payment.method
        reference = payment.reference ?? ""
        quote = nil
        step = .people
    }

    /// Un error con respuesta: los datos que la API no aceptó junto a su dato; los que no están a la vista, y lo
    /// demás, arriba.
    private func apply(_ error: any Error, during what: String) {
        if let rejected = error as? StaffRejected {
            let fields = Self.fields(rejected.fields)
            // La API dice que el evento tiene funciones aunque no se conozca ninguna.
            if fields["sessionId"] != nil { needsSession = true }
            fieldErrors = fields
            if fields.keys.contains(where: { $0 != "reference" }) {
                step = .people
                quote = nil
            }
            let hidden = fields.filter { !isShown($0.key) }.map(\.value).sorted()
            problem = fields.isEmpty ? rejected.message : hidden.isEmpty ? nil : Sentences.join(hidden)
            return
        }
        let appError = AppError(error)
        problem = appError.reason == .offline ? BoxOfficeText.offline : StaffText.failure(appError, doing: what)
    }

    /// Ese dato se ve en la pantalla ahora, con su texto junto.
    private func isShown(_ field: String) -> Bool {
        let parts = field.split(separator: ".").map(String.init)
        switch parts.first {
        case "reference": return step == .charge && method == .terminal
        case "sessionId": return step == .people && needsSession
        case "general": return step == .people
        case "name", "phone", "birthDate":
            guard step == .people, parts.count == 2, let index = Int(parts[1]), people.indices.contains(index) else { return false }
            return parts[0] != "birthDate" || people[index].birthDate != nil
        default: return false
        }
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
            } else if field == "input.sessionId" || field == "sessionId" {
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
                // Recortado como lo recorta la API (`PhoneNumber.trimmed`): es lo que se manda.
                let phone = PhoneNumber.trimmed(person.phone)
                return WalkIn(
                    name: person.name.trimmingCharacters(in: .whitespaces),
                    birthDate: person.birthDate,
                    phone: phone.isEmpty ? nil : phone
                )
            }
        )
    }
}
