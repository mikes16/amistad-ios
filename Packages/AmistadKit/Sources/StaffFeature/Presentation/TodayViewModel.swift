import AmistadCore
import Foundation
import Observation

/// «Hoy»: los eventos de hoy (la fecha de la iglesia, no la del teléfono) donde tengo un permiso que alcanza hoy, con
/// qué puedo hacer en cada uno y qué funciones me tocan. Un evento cancelado lo dice.
///
/// Lo pide `staffAssignments(date)`. Cuenta como cargado solo cuando llegó: cancelado no es error y se pide de
/// nuevo al volver. Lo que llega con otra sesión no se muestra.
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

    /// Los eventos de hoy, si son de esta sesión.
    public var state: ViewState<[StaffAssignment]> {
        guard session.isSignedIn, loadedGeneration == session.generation else { return .loading }
        return loadedState
    }

    private var loadedState: ViewState<[StaffAssignment]> = .loading
    private var loadedGeneration: Int?
    /// La sesión de la carga en camino: no se pide dos veces para la misma, pero la de otra sesión no detiene a la nueva.
    private var loadingGeneration: Int?
    private let repository: any StaffRepository
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let permissions: (any NotificationPermissions)?
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - profile: mis permisos (de la entrada), para saludar.
    ///   - permissions: las notificaciones, para ofrecer activarlas.
    public init(
        repository: any StaffRepository,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        permissions: (any NotificationPermissions)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.session = session
        self.profile = profile
        self.permissions = permissions
        self.now = now
    }

    /// Cambia con cada entrada y cada salida: la pantalla vuelve a cargar.
    public var sessionGeneration: Int { session.generation }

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

    /// Al aparecer, al volver al frente y al jalar para refrescar.
    public func load() async {
        let generation = session.generation
        guard session.isSignedIn, loadingGeneration != generation else { return }
        if loadedGeneration != generation {
            loadedState = .loading
            loadedGeneration = generation
        }
        loadingGeneration = generation
        defer { if loadingGeneration == generation { loadingGeneration = nil } }
        loadedState.startLoading()
        do {
            let assignments = try await repository.assignments(on: CalendarDay(now()))
            guard session.generation == generation else { return }
            loadedState = assignments.isEmpty ? .empty : .loaded(assignments)
        } catch {
            // Cancelada (se fue de la pantalla): no es un error; al volver se pide de nuevo.
            guard session.generation == generation, !isCancellation(error) else { return }
            loadedState.fail(with: error)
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
