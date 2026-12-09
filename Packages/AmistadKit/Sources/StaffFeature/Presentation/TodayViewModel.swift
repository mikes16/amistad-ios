import AmistadCore
import Foundation
import Observation

/// «Hoy»: los eventos de hoy (la fecha de la iglesia, no la del teléfono) donde tengo un permiso que alcanza hoy, con
/// qué puedo hacer en cada uno y qué funciones me tocan. Un evento cancelado lo dice.
///
/// Lo pide `staffAssignments(date)` al aparecer, al volver al frente, al jalar para refrescar y cuando cambia la
/// fecha de la iglesia con la app abierta (`keepCurrent`): lo de ayer no se muestra como de hoy. Sin respuesta del
/// servidor, muestra los eventos de hoy de mis permisos (los guardados, si no hay red), sin horarios. Cancelado no es
/// error y se pide de nuevo al volver. Lo que llega con otra sesión no se muestra.
@MainActor
@Observable
public final class TodayViewModel {
    /// Un evento de hoy, como se muestra.
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        /// «Funciones: 6:00 p.m. y 8:00 p.m.» o «De 6:00 p.m. a 10:00 p.m.».
        public let when: String?
        /// «Entrada · Taquilla».
        public let permissions: String
        public let isCancelled: Bool
    }

    /// Los eventos de hoy, si son de esta sesión y de la fecha de hoy.
    public var state: ViewState<[StaffAssignment]> {
        guard session.isSignedIn, loadedGeneration == session.generation, loadedDay == CalendarDay(now()) else { return .loading }
        return loadedState
    }

    /// El servidor no contestó: lo que se ve sale de mis permisos, sin horarios.
    public var isOffline: Bool {
        state.value != nil && loadedOffline
    }

    private var loadedState: ViewState<[StaffAssignment]> = .loading
    private var loadedGeneration: Int?
    private var loadedDay: CalendarDay?
    private var loadedOffline = false
    /// La sesión de la carga en camino: no se pide dos veces para la misma, pero la de otra sesión no detiene a la nueva.
    private var loadingGeneration: Int?
    private let repository: any StaffRepository
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let profileSource: @MainActor () -> StaffEntryViewModel.Source?
    private let refreshProfile: @MainActor () async -> Void
    private let permissions: (any NotificationPermissions)?
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let clock: ServerClock?

    /// - Parameters:
    ///   - profile: mis permisos (de la entrada), para saludar y para los eventos de hoy sin red.
    ///   - source: de dónde salieron mis permisos (de la entrada): cuando vuelven a venir del servidor (volvió la red),
    ///     la pantalla vuelve a cargar.
    ///   - refresh: jalar para refrescar también vuelve a pedir mis permisos.
    ///   - permissions: las notificaciones, para ofrecer activarlas.
    ///   - sleep: cómo se espera entre revisiones de la fecha; las pruebas no esperan.
    ///   - clock: qué tan atrasado o adelantado va el reloj del teléfono contra el del servidor.
    public init(
        repository: any StaffRepository,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        source: @escaping @MainActor () -> StaffEntryViewModel.Source? = { nil },
        refresh: @escaping @MainActor () async -> Void = {},
        permissions: (any NotificationPermissions)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        clock: ServerClock? = nil
    ) {
        self.repository = repository
        self.session = session
        self.profile = profile
        profileSource = source
        refreshProfile = refresh
        self.permissions = permissions
        self.now = now
        self.sleep = sleep
        self.clock = clock
    }

    /// «El reloj de este teléfono va 5 min atrasado: ajústalo.», si pasa de 2 minutos (`ServerClock`).
    public var clockNotice: String? {
        clock?.notice
    }

    /// Cambia con cada entrada y cada salida, con la fecha de la iglesia y cuando cambia de dónde salieron mis permisos
    /// (volvió la red): la pantalla vuelve a cargar.
    public var reloadKey: String {
        let source = profileSource().map { if case .saved(let date) = $0 { "guardados \(date.millisecondsSince1970)" } else { "servidor" } } ?? "-"
        return "\(session.generation)|\(CalendarDay(now()).iso)|\(source)"
    }

    /// «Sábado 12 de diciembre».
    public var today: String { Fmt.longDay(now()) }

    /// «Hola» o «Hola, Daniel».
    public var greeting: String {
        let first = profile()?.name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "Hola" : "Hola, \(first)"
    }

    /// «Activar notificaciones» se ofrece mientras no se ha preguntado.
    public var offersNotifications: Bool {
        permissions?.permission == .notDetermined
    }

    public func requestNotifications() async {
        await permissions?.requestPermission()
    }

    public var rows: [Row] {
        let date = now()
        return (state.value ?? []).map { assignment in
            Row(
                id: assignment.id,
                title: assignment.title.localized,
                when: Self.when(assignment),
                permissions: assignment.permissions(at: date).map(\.title).joined(separator: " · "),
                isCancelled: assignment.cancelled
            )
        }
    }

    /// Al aparecer, al volver al frente y cuando cambia la fecha.
    public func load() async {
        let generation = session.generation
        guard session.isSignedIn, loadingGeneration != generation else { return }
        let day = CalendarDay(now())
        if loadedGeneration != generation || loadedDay != day {
            loadedState = .loading
            loadedGeneration = generation
            loadedDay = day
            loadedOffline = false
        }
        loadingGeneration = generation
        defer { if loadingGeneration == generation { loadingGeneration = nil } }
        loadedState.startLoading()
        do {
            let assignments = try await repository.assignments(on: day)
            guard session.generation == generation, loadedDay == day else { return }
            loadedState = assignments.isEmpty ? .empty : .loaded(assignments)
            loadedOffline = false
        } catch {
            // Cancelada (se fue de la pantalla): no es un error; al volver se pide de nuevo.
            guard session.generation == generation, loadedDay == day, !isCancellation(error) else { return }
            if StaffEntryViewModel.serverDidNotAnswer(error), loadedState.value == nil, let offline = offlineAssignments(on: day) {
                loadedState = offline.isEmpty ? .empty : .loaded(offline)
                loadedOffline = true
            } else {
                loadedState.fail(with: error)
            }
        }
    }

    /// Jalar para refrescar: mis permisos y los eventos de hoy.
    public func refresh() async {
        await refreshProfile()
        await load()
    }

    /// Mientras la pantalla está a la vista: si cambió la fecha de la iglesia, vuelve a cargar. Termina al
    /// cancelarse su tarea.
    public func keepCurrent(every interval: Duration = .seconds(60)) async {
        while !Task.isCancelled {
            do {
                try await sleep(interval)
            } catch {
                return
            }
            if loadedDay != CalendarDay(now()) { await load() }
        }
    }

    /// Los eventos de hoy según mis permisos, sin horarios ni reglas de entrada.
    private func offlineAssignments(on day: CalendarDay) -> [StaffAssignment]? {
        guard let profile = profile() else { return nil }
        let date = now()
        return profile.events
            .filter { $0.startsOn <= day && day <= $0.endsOn && !$0.permissions(at: date).isEmpty }
            .sorted { ($0.startsOn, $0.id) < ($1.startsOn, $1.id) }
            .map { event in
                StaffAssignment(
                    id: event.id, title: event.title, startsOn: event.startsOn, endsOn: event.endsOn, cancelled: false,
                    ticketing: .unknown, checkinMode: .unknown, reentryAllowed: false, credentials: [], points: [],
                    grants: event.grants, days: [], sessions: []
                )
            }
    }

    /// Las funciones de hoy que me tocan, o el horario del día.
    static func when(_ assignment: StaffAssignment) -> String? {
        let sessions = assignment.sessions.filter { !$0.cancelled }
        if !sessions.isEmpty {
            let times = sessions.map { Fmt.time($0.startsAt) }
            let list = times.count == 1 ? times[0] : times.dropLast().joined(separator: ", ") + " y " + times[times.count - 1]
            return sessions.count == 1 ? "Función \(list)" : "Funciones: \(list)"
        }
        if let day = assignment.days.first, let start = Fmt.time(clock: day.startTime) {
            if let end = Fmt.time(clock: day.endTime) { return "De \(start) a \(end)" }
            return "Desde \(start)"
        }
        return nil
    }
}
