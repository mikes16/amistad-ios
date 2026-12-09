import AmistadCore
import Foundation
import Observation

/// «Mis eventos»: mis registros y los de mi familia, de los eventos que vienen o de los que ya pasaron; y, con
/// los próximos, mis lugares en listas de espera (en la fila o con un lugar ofrecido).
@MainActor
@Observable
public final class MyEventsViewModel {
    /// Próximos o anteriores; la pantalla carga la lista que se ve.
    public var scope: RegistrationScope = .upcoming

    /// Cada lista, con la sesión con que se pidió.
    private var lists: [RegistrationScope: (state: ViewState<[MyEventRow]>, generation: Int)] = [:]
    /// Mis lugares en listas de espera, con la sesión con que se pidieron.
    private var waiting: (rows: [WaitlistRow], generation: Int)?
    private let repository: any MyRegistrationsRepository
    private let waitlist: (any WaitlistRepository)?
    private let isWaitlistEnabled: @MainActor () -> Bool
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - waitlist: mis lugares en listas de espera; sin ella, no se muestran.
    ///   - isWaitlistEnabled: si el registro está encendido en la configuración remota (`features.registration`):
    ///     apagado, no hay listas de espera.
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        repository: any MyRegistrationsRepository,
        waitlist: (any WaitlistRepository)? = nil,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        isWaitlistEnabled: @escaping @MainActor () -> Bool = { true },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.waitlist = waitlist
        self.isWaitlistEnabled = isWaitlistEnabled
        self.session = session
        self.changes = changes
        self.now = now
    }

    public var isSignedIn: Bool { session.isSignedIn }

    /// Cambia al entrar o salir y cada vez que me registro o cancelo: la lista vuelve a cargar.
    public var reloadKey: [Int] { [session.generation, changes.version] }

    /// La lista que se ve. Sin sesión, vacía; la de otra sesión no cuenta.
    public var state: ViewState<[MyEventRow]> {
        guard session.isSignedIn else { return .empty }
        guard let list = lists[scope], list.generation == session.generation else { return .loading }
        return list.state
    }

    /// Mis lugares en listas de espera, con los próximos. Lo de otra sesión no se ve.
    public var waitlistRows: [WaitlistRow] {
        guard scope == .upcoming, session.isSignedIn, isWaitlistEnabled(), let waiting,
              waiting.generation == session.generation else { return [] }
        return waiting.rows
    }

    /// Carga la lista que se ve.
    public func load() async {
        let scope = scope
        guard session.isSignedIn else {
            lists = [:]
            waiting = nil
            return
        }
        if scope == .upcoming {
            async let rows: Void = loadWaitlist()
            await loadList(scope)
            await rows
        } else {
            await loadList(scope)
        }
    }

    private func loadList(_ scope: RegistrationScope) async {
        let generation = session.generation
        let version = changes.version
        var list = lists[scope].flatMap { $0.generation == generation ? $0.state : nil } ?? .loading
        list.startLoading()
        lists[scope] = (list, generation)
        do {
            let registrations = try await repository.registrations(scope)
            // De otra sesión, o pedida antes de registrarme o cancelar: ya viene lo nuevo.
            guard session.generation == generation, changes.version == version else { return }
            let now = now()
            let rows = registrations.map { MyEventRow($0, now: now) }
            lists[scope] = (rows.isEmpty ? .empty : .loaded(rows), generation)
        } catch {
            guard session.generation == generation, changes.version == version else { return }
            list.fail(with: error)
            lists[scope] = (list, generation)
        }
    }

    /// Mis entradas vigentes, con su evento. Si falla, se queda lo que había: la lista de registros no depende
    /// de esto.
    private func loadWaitlist() async {
        guard let waitlist, isWaitlistEnabled() else {
            waiting = nil
            return
        }
        let generation = session.generation
        let version = changes.version
        guard let entries = try? await waitlist.entries(eventId: nil) else { return }
        let active = entries.filter(\.isActive)
        var events: [String: WaitlistEvent] = [:]
        await withTaskGroup(of: (String, WaitlistEvent?).self) { group in
            for id in Set(active.map(\.eventId)) {
                group.addTask { (id, try? await waitlist.event(id: id)) }
            }
            for await (id, event) in group {
                events[id] = event
            }
        }
        guard session.generation == generation, changes.version == version else { return }
        let now = now()
        // Si no llegó el evento de una entrada, se ve igual (sin su nombre): un lugar ofrecido no se esconde.
        let rows = active.map { entry in
            let info = events[entry.eventId]
            return WaitlistRow(entry, event: info?.event, sessionStartsAt: entry.sessionId.flatMap { info?.sessionStarts[$0] }, now: now)
        }
        let later = CalendarDay(year: 9999, month: 12, day: 31)
        waiting = (rows.sorted { ($0.event?.startsOn ?? later, $0.id) < ($1.event?.startsOn ?? later, $1.id) }, generation)
    }
}

/// Un lugar en una lista de espera, en «Mis eventos». Lleva al evento, donde están «Registrarme ahora» y «Salir
/// de la lista».
public struct WaitlistRow: Identifiable, Equatable, Sendable {
    public let entry: WaitlistEntry
    /// `nil` si no se pudo traer: la fila se ve con lo que hay.
    public let event: RegisteredEvent?
    public let month: String?
    public let day: String?
    public let title: String
    /// «Vas en el lugar 3» o «Tienes 2 lugares apartados hasta el …».
    public let detail: String

    public var id: WaitlistEntry.ID { entry.id }

    /// «Función del viernes 18 de diciembre, 6:00 p.m.», si la entrada es de una función: dos entradas del mismo
    /// evento no se ven iguales.
    public let session: String?

    init(_ entry: WaitlistEntry, event: RegisteredEvent?, sessionStartsAt: Date?, now: Date) {
        self.entry = entry
        self.event = event
        month = event?.startsOn.date.map(Fmt.shortMonth)
        day = event.map { String($0.startsOn.day) }
        title = event?.title.localized ?? "Evento con lista de espera"
        session = sessionStartsAt.map(Fmt.session)
        detail = Self.detail(of: entry, at: now)
    }

    /// Lo que pasa con el lugar a la hora `now`: el lugar ofrecido tiene reloj.
    public func detail(at now: Date) -> String {
        Self.detail(of: entry, at: now)
    }

    static func detail(of entry: WaitlistEntry, at now: Date) -> String {
        switch entry.status {
        case .offered:
            guard let until = entry.offerExpiresAt, entry.offerIsOpen(at: now) else {
                return "Venció el lugar que te apartamos"
            }
            let places = entry.partySize == 1 ? "1 lugar apartado" : "\(entry.partySize) lugares apartados"
            return "Tienes \(places) hasta el \(Fmt.dayAndTimeInSentence(until))"
        default:
            return entry.position.map { "Lista de espera · vas en el lugar \($0)" } ?? "Lista de espera"
        }
    }
}

/// Un registro en «Mis eventos».
public struct MyEventRow: Identifiable, Equatable, Sendable {
    public let registration: MyRegistration
    public let month: String?
    public let day: String
    public let title: String
    /// «Falta pagar $250», si falta; «Venció el plazo de pago» si ya pasó la fecha y la API todavía no lo
    /// marca vencido; «Termina tu pago · quedan 12 min» si está apartado mientras se paga con tarjeta. A la hora
    /// en que se cargó; la pantalla lo vuelve a pedir con `detail(at:)` para que el reloj avance.
    public let detail: String?
    /// El estado del registro; `nil` si la API mandó uno que la app no conoce.
    public let badge: StatusBadge?

    public var id: MyRegistration.ID { registration.id }

    init(_ registration: MyRegistration, now: Date) {
        self.registration = registration
        month = registration.event.startsOn.date.map(Fmt.shortMonth)
        day = String(registration.event.startsOn.day)
        title = registration.event.title.localized
        detail = Self.detail(of: registration, at: now)
        badge = StatusBadge(registration)
    }
}

extension MyEventRow {
    /// Lo que falta pagar a la hora `now`.
    public func detail(at now: Date) -> String? {
        Self.detail(of: registration, at: now)
    }

    static func detail(of registration: MyRegistration, at now: Date) -> String? {
        guard registration.balanceDue > 0, let due = registration.paymentDue(at: now) else { return nil }
        switch due {
        case .cardHold(let until):
            return "Termina tu pago · \(Fmt.timeLeft(until: until, now: now) ?? "venció el apartado")"
        case .cardHoldExpired:
            return "Venció el apartado"
        case .payByPassed:
            return "Venció el plazo de pago"
        case .payBy, .unpaid:
            return "Falta pagar \(Fmt.money(registration.balanceDue))"
        }
    }
}

/// El estado de un registro, como etiqueta.
public struct StatusBadge: Equatable, Sendable {
    public enum Tone: Sendable {
        case neutral, success, warning
    }

    public let text: String
    public let tone: Tone

    /// `nil` si la API mandó un estado que la app no conoce.
    init?(_ registration: MyRegistration) {
        if registration.event.cancelled {
            self.init(text: "Evento cancelado", tone: .warning)
            return
        }
        // La iglesia canceló la función y la API todavía no cancela el registro (lo hace segundos después).
        if registration.sessionCancelled, [.confirmed, .pendingPayment, .waitlisted].contains(registration.status) {
            self.init(text: "Función cancelada", tone: .warning)
            return
        }
        switch registration.status {
        case .confirmed: self.init(text: "Confirmado", tone: .success)
        case .pendingPayment: self.init(text: "Pago pendiente", tone: .warning)
        case .waitlisted: self.init(text: "Lista de espera", tone: .neutral)
        case .cancelled: self.init(text: "Cancelado", tone: .neutral)
        case .expired: self.init(text: "Vencido", tone: .neutral)
        case .unknown: return nil
        }
    }

    init(text: String, tone: Tone) {
        self.text = text
        self.tone = tone
    }
}
