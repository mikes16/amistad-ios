import AmistadCore
import Foundation
import Observation

/// «Mis eventos»: mis registros y los de mi familia, de los eventos que vienen o de los que ya pasaron.
@MainActor
@Observable
public final class MyEventsViewModel {
    /// Próximos o anteriores; la pantalla carga la lista que se ve.
    public var scope: RegistrationScope = .upcoming

    /// Cada lista, con la sesión con que se pidió.
    private var lists: [RegistrationScope: (state: ViewState<[MyEventRow]>, generation: Int)] = [:]
    private let repository: any MyRegistrationsRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let now: @Sendable () -> Date

    /// - Parameter now: la hora de ahora; las pruebas la fijan.
    public init(
        repository: any MyRegistrationsRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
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

    /// Carga la lista que se ve.
    public func load() async {
        let scope = scope
        guard session.isSignedIn else {
            lists = [:]
            return
        }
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
