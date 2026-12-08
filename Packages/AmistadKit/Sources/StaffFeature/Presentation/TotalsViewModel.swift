import AmistadCore
import Foundation
import Observation

/// Los totales de un evento (permiso Totales): inscritos, llegadas y las que faltan, gafetes y pulseras, pagos por
/// forma de pago y lo que falta por cobrar, por función (o por día) y en total, dentro de mi alcance.
///
/// Se piden al abrir, al jalar y cada cierto tiempo con la pantalla a la vista, y dicen de cuándo son (`generatedAt`).
/// Sin red se queda lo último, con su hora. No se guardan entre sesiones ni en el teléfono. Sin el permiso (se quitó o
/// venció) la pantalla se cierra con el aviso; lo que llega con otra sesión no se muestra.
@MainActor
@Observable
public final class TotalsViewModel {
    /// Una fila, como se muestra.
    public struct Row: Identifiable, Equatable, Sendable {
        /// Una forma de pago: «Efectivo · 31 pagos · $10,850».
        public struct Line: Equatable, Sendable {
            public let title: String
            public let detail: String
            public let amount: String
        }

        public let id: String
        /// «Total», «Sábado 12 de diciembre», «Función de las 6:00 p.m.».
        public let title: String
        /// «Sáb 12», «6:00 p.m.»: corto, para elegir.
        public let short: String
        public let registered: Int
        public let arrived: Int
        /// Las inscritas que no han llegado.
        public let missing: Int
        /// De 0 a 1.
        public let arrivedShare: Double
        /// «Llegaron hoy» (por día) o «Llegaron».
        public let arrivedTitle: String
        /// «Gafetes entregados: 198».
        public let credentials: [String]
        public let payments: [Line]
        /// «12 personas con pago pendiente · faltan $3,000».
        public let pending: String?
    }

    public let eventId: String
    public private(set) var totals: StaffTotals?
    public private(set) var isLoading = false
    /// La última vez no se pudo (sin red o falla): por qué.
    public private(set) var problem: String?
    /// La fila elegida (`Row.id`); `nil`: la primera.
    public var selected: String?

    private var loadedGeneration: Int?
    private let repository: any TotalsRepository
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    /// Cada cuánto se vuelven a pedir con la pantalla a la vista.
    public static let refreshEvery: Duration = .seconds(60)

    public init(
        eventId: String,
        repository: any TotalsRepository,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.eventId = eventId
        self.repository = repository
        self.session = session
        self.profile = profile
        self.now = now
        self.sleep = sleep
    }

    // MARK: - Lo que se muestra

    private var event: StaffEvent? { profile()?.event(eventId) }

    public var title: String { event?.title.localized ?? "Totales" }

    /// Tengo Totales vigente en el evento.
    public var hasPermission: Bool { !(event?.grants(.totals, at: now()).isEmpty ?? true) && session.isSignedIn }

    /// Lo que se ve, si es de esta sesión y todavía tengo el permiso.
    public var visible: StaffTotals? {
        loadedGeneration == session.generation && hasPermission ? totals : nil
    }

    /// Las filas: cada función o día, y el total (que también cuenta los registros a todo el evento y sus pagos).
    public var rows: [Row] {
        guard let totals = visible else { return [] }
        let perDay = totals.checkinMode == .perDay
        let byRow = totals.rows.enumerated().map { index, row in Self.row(row, id: "\(index)", perDay: perDay) }
        return byRow + [Self.row(totals.total, id: "total", perDay: false)]
    }

    /// La fila que se ve.
    public var current: Row? {
        let rows = rows
        return rows.first { $0.id == selected } ?? rows.first
    }

    /// «Actualizado a las 6:42 p.m. · hace 1 min».
    public func updated(at date: Date) -> String? {
        guard let totals = visible else { return nil }
        return "Actualizado a las \(Fmt.time(totals.generatedAt)) · \(StaffText.age(of: totals.generatedAt, now: date))"
    }

    /// «Lo ves porque tienes permiso de Totales: todo el evento».
    public var scope: String {
        let grants = event?.grants(.totals, at: now()) ?? []
        return grants.contains(where: \.isEventWide)
            ? "Lo ves porque tienes permiso de Totales en todo el evento."
            : "Lo ves porque tienes permiso de Totales: solo las funciones y días de tu permiso."
    }

    /// Sin permiso, el aviso.
    public var closedNotice: String? {
        hasPermission ? nil : "Ya no tienes el permiso de Totales en este evento."
    }

    // MARK: - Cargar

    /// Al abrir, al jalar y cada cierto tiempo. Sin red se queda lo último, con su hora.
    public func load() async {
        guard hasPermission, !isLoading else { return }
        let generation = session.generation
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await repository.totals(eventId: eventId)
            guard session.generation == generation else { return }
            totals = fresh
            loadedGeneration = generation
            problem = nil
        } catch {
            guard session.generation == generation else { return }
            if loadedGeneration != generation { totals = nil }
            let appError = AppError(error)
            problem = switch appError.reason {
            case .offline: visible == nil ? "Sin conexión. Los totales necesitan red." : "Sin conexión: son los de la última vez."
            default: StaffText.failure(appError, doing: "traer los totales")
            }
        }
    }

    /// Con la pantalla a la vista: los pide cada `refreshEvery`. Termina al cancelarse su tarea.
    public func keepFresh() async {
        while !Task.isCancelled {
            do {
                try await sleep(Self.refreshEvery)
            } catch {
                return
            }
            await load()
        }
    }

    // MARK: - Filas

    static func row(_ row: TotalsRow, id: String, perDay: Bool) -> Row {
        let missing = max(0, row.registered - row.arrived)
        let (title, short) = names(row)
        return Row(
            id: id,
            title: title,
            short: short,
            registered: row.registered,
            arrived: row.arrived,
            missing: missing,
            arrivedShare: row.registered > 0 ? min(1, Double(row.arrived) / Double(row.registered)) : 0,
            arrivedTitle: perDay ? "Llegaron ese día" : "Llegaron",
            credentials: row.credentials.filter { $0.kind != .unknown }.map { "\(plural($0.kind)) entregados: \($0.count)" },
            payments: row.payments.map { payment in
                Row.Line(
                    title: method(payment.method),
                    detail: payment.count == 1 ? "1 pago" : "\(payment.count) pagos",
                    amount: Fmt.money(payment.amountCents)
                )
            },
            pending: row.pendingPayment > 0 || row.amountDueCents > 0
                ? "\(StaffText.people(row.pendingPayment)) con pago pendiente · faltan \(Fmt.money(row.amountDueCents))"
                : nil
        )
    }

    /// El nombre de una fila, de su etiqueta: «2026-12-12» es un día y «2026-12-12 18:00» una función (la hora de la
    /// iglesia). Lo que no se entiende se dice tal cual.
    static func names(_ row: TotalsRow) -> (title: String, short: String) {
        if row.sessionId == nil, row.dayId == nil { return ("Total", "Total") }
        let parts = row.label.split(separator: " ")
        guard let day = parts.first.flatMap({ CalendarDay(iso: String($0)) }), let date = day.date else { return (row.label, row.label) }
        if parts.count == 2 {
            let clock = parts[1].split(separator: ":").compactMap { Int($0) }
            if clock.count == 2,
               let start = ChurchTime.calendar.date(bySettingHour: clock[0], minute: clock[1], second: 0, of: date) {
                return ("Función del \(StaffText.momentInSentence(start))", "\(Fmt.shortWeekday(start)) \(Fmt.time(start))")
            }
        }
        return (Fmt.longDay(date), "\(Fmt.shortWeekday(date)) \(day.day)")
    }

    static func method(_ method: PaymentMethod) -> String {
        switch method {
        case .card: "En línea con tarjeta"
        case .cash: "Efectivo en taquilla"
        case .terminal: "Terminal en taquilla"
        case .unknown: "Otra forma de pago"
        }
    }

    static func plural(_ kind: CredentialKind) -> String {
        switch kind {
        case .badge: "Gafetes"
        case .wristband: "Pulseras"
        case .kit: "Kits"
        case .unknown: "Otros"
        }
    }
}
