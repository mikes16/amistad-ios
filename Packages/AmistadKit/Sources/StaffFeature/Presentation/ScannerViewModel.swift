import AmistadCore
import Foundation
import Observation

/// Escanear en la puerta, con o sin señal.
///
/// **El turno.** Al empezar se eligen el punto y, si hace falta, la función (de las de hoy dentro de mi alcance, y las
/// de ayer que siguen abiertas); el día sale de la fecha de la iglesia. Quedan a la vista y cambiarlos es explícito
/// («Cambiar»). Con función, el turno es de esa función y sirve mientras no termine (hasta 2 h después de su fin, o 6 h
/// después de su inicio si no tiene fin), aunque cambie la fecha. Sin función, es de una fecha: al cambiar la fecha se
/// avisa y se vuelve a elegir; nunca se deja de leer sin decir por qué. Al abrir se baja la lista completa (no solo lo
/// que cambió) y las reglas del evento (`staffAssignments`), que se guardan para escanear sin red; a la vista, la lista
/// se actualiza cada cierto tiempo.
///
/// **Cada código.** El teléfono decide en el momento, sin esperar a la red (`Door`): la forma, la firma con la llave de
/// su `keyId`, la huella en la lista guardada y las reglas del evento. Si la huella no está en la lista (o no hay
/// llave para la firma) y hay red, se actualiza la lista (o mis permisos) y se revisa otra vez. Con un pase, o un
/// registro de una persona, la entrada se marca de inmediato; con un boleto de varias personas se elige quiénes
/// entran (por omisión, todas las que pueden). La entrada se escribe en el teléfono **antes** de decir «pasa» y se
/// sube en cuanto hay red; si la API dice otra cosa, se ve en el historial.
///
/// **Antirrebote.** El mismo código leído varias veces seguidas (sin otro en medio y con menos de 3 s entre lecturas)
/// es un solo escaneo, y no vuelve a contar hasta 10 s después de que se quitó su resultado (quien acaba de pasar
/// sigue con el teléfono enfrente). Mientras hay un resultado a la vista, mientras se revisa o se escribe una entrada,
/// o con algo encima del escáner, no se lee otro; un código que llega en ese momento no cuenta para el antirrebote: se
/// lee en cuanto se pueda.
///
/// **Revisar en el servidor** tiene un tope (`checkTimeout`, unos 8 s) y se puede dejar de esperar: la fila no se
/// detiene por una red mala.
///
/// **Permisos.** Si mi Entrada se quita o vence a medio turno, se deja de escanear; lo pendiente se sigue subiendo. El
/// vencimiento (y el fin del turno) se mide con la hora que cuenta en la entrada de Servidores (`permissionTime`: la del
/// teléfono, nunca antes de la más tarde que ya se vio, guardada con mis permisos): atrasar el reloj no revive un
/// permiso, ni volviendo a abrir el escáner.
@MainActor
@Observable
public final class ScannerViewModel {
    public enum Stage: Equatable, Sendable {
        case loading
        /// Sin Entrada vigente en el evento.
        case noPermission
        /// Sin lista guardada (se está bajando, o no hay red).
        case noRoster
        /// Sin las reglas del evento: nunca se abrió con red.
        case noRules
        /// El evento tiene un modo de entrada que esta versión no conoce: hay que actualizar la app.
        case needsUpdate
        /// Hay que elegir punto o función (también si el turno guardado ya no sirve: cambió la fecha o terminó su
        /// función; `shiftNotice` dice por qué).
        case choosingShift
        case scanning
    }

    /// Lo que se ve encima de la cámara después de leer un código.
    public struct Result: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// Revisando en el servidor (la lista o mis permisos).
            case checking
            /// Pueden pasar: elegir quiénes entran.
            case choose
            /// La entrada quedó marcada.
            case entered
            /// No se marca nada: ya entró, no pasa, falta pagar…
            case verdict
            /// No se pudo escribir en el teléfono: no se marcó.
            case notSaved
            /// Acaba de pagar: se está actualizando la lista para marcar su entrada.
            case paidUpdating
            /// Acaba de pagar, pero la lista no llegó a tiempo con sus boletos: «Reintentar».
            case paidNotUpdated
        }

        public enum Tone: Equatable, Sendable {
            case pass, caution, stop
        }

        public struct Person: Identifiable, Equatable, Sendable {
            public let id: String
            public let name: String
            /// «Ya entró a las 5:42 p.m.», «Ya no tiene lugar».
            public let note: String?
            /// Se puede elegir para entrar.
            public let selectable: Bool
        }

        public let kind: Kind
        public let tone: Tone
        /// «Pasa», «Ya entró», «No pasa», «Falta pagar»…
        public let title: String
        /// «Daniel Ramírez · 4 personas · pagado».
        public let subtitle: String?
        /// Por qué, cuándo, qué hacer.
        public let detail: String?
        public let people: [Person]
        /// «Primera llegada: entrega gafete y pulsera.»
        public let credentials: String?
        /// Para «Ver registro».
        public let registration: RosterRegistration?
        /// Se ofrece buscar a mano (no se pudo comprobar, o no está en la lista).
        public let offersSearch: Bool
        /// «Falta pagar» y puedo cobrarlo aquí (Taquilla que alcanza el registro, con red): cuánto.
        public var collectCents: Int?
    }

    /// La señal (vibración y sonido) del último resultado: cambia con cada uno.
    public struct Signal: Equatable, Sendable {
        public let id: Int
        public let passes: Bool
    }

    /// Cuántas personas entraron ya (según el modo: en esta función, hoy o al evento) de cuántas hay en la lista.
    public struct Arrivals: Equatable, Sendable {
        public let title: String
        public let entered: Int
        public let total: Int
    }

    /// El mismo código otra vez antes de esto es el mismo escaneo.
    public static let debounce: TimeInterval = 3
    /// Después de quitar un resultado, su código no vuelve a contar hasta pasado esto.
    public static let quietAfterResult: TimeInterval = 10
    /// La lista se actualiza sola cada tanto con el escáner a la vista.
    public static let syncEvery: Duration = .seconds(120)
    /// El turno sin función era de otra fecha.
    public static let dateChanged = "Cambió la fecha: elige otra vez dónde estás sirviendo para seguir escaneando."
    /// La función del turno ya terminó.
    public static let sessionEnded = "La función de tu turno ya terminó: elige otra vez dónde estás sirviendo para seguir escaneando."

    public let eventId: String
    /// La búsqueda de la lista (7a), para marcar a mano.
    public let search: RosterViewModel
    public private(set) var result: Result?
    public private(set) var signal: Signal?
    /// Quiénes entran, al elegir.
    public var selection: Set<String> = []
    public private(set) var isRecording = false
    /// Las reglas no llegaron y no hay guardadas: por qué.
    public private(set) var rulesProblem: String?
    /// Lo que está a la vista se decidió sin el servidor (sin red al escanear, o no contestó a tiempo): `offline` de la
    /// entrada que se marque.
    private var decidedOffline = false
    private let clock: ServerClock?
    public private(set) var isSyncing = false
    public private(set) var syncStatus: OfflineRosters.Status?
    /// Lo que se elige al empezar o cambiar el turno.
    public var draftPoint: String?
    public var draftSession: String?
    public private(set) var arrivals: Arrivals?
    /// El escáner está a la vista y sin nada encima (búsqueda, historial, un registro, un aviso): solo entonces se lee.
    /// Lo pone la pantalla.
    public var isOnScreen = false

    private var loadedGeneration: Int?
    /// La sesión con la que ya se abrió: volver de otra pantalla no repite la apertura (ni la bajada completa).
    private var openedGeneration: Int?
    private var rules: DoorRules?
    private var shift: ScanShift?
    private var roster: StoredRoster?
    private var marked: [KnownCheckin] = []
    private var choosingShift = false
    private var decision: DoorDecision?
    private var lastRead: (text: String, at: Date)?
    /// El código del resultado a la vista y, quitado, hasta cuándo no vuelve a contar.
    private var shownCode: String?
    private var quiet: (text: String, until: Date)?
    /// Se está revisando o escribiendo un código.
    private var isBusy = false
    /// Para dejar de esperar al servidor.
    private var stopWaiting: AsyncStream<Bool>.Continuation?
    private var signals = 0
    /// Si mis permisos recién pedidos llegaron del servidor (al revisar una llave que no tengo).
    @ObservationIgnored private var profileAnswered = false
    /// El registro al que se le está cobrando desde «Falta pagar», con el código escaneado.
    @ObservationIgnored private var collecting: (registrationId: String, code: String?)?
    /// Un registro recién vendido en taquilla que hay que marcar en cuanto se pueda («Marcar entrada ahora»).
    @ObservationIgnored private var admitting: RosterRegistration?
    /// Los registros vendidos que ya se pidió marcar: volver al escáner no los vuelve a pasar.
    @ObservationIgnored private var admitted: Set<String> = []
    /// El registro que acaba de pagar desde «Falta pagar» y espera la lista al día para marcar su entrada.
    @ObservationIgnored private var paidRegistration: (id: String, name: String)?
    private let repository: any StaffRepository
    private let rosters: OfflineRosters
    private let scans: ScanQueue
    private let session: any SessionStatus
    private let profile: @MainActor () -> StaffProfile?
    private let refreshProfile: @MainActor () async -> Bool
    private let sharedTime: @MainActor () -> Date
    private let crypto: any TicketCrypto
    private let isOnline: @MainActor () -> Bool
    private let now: @Sendable () -> Date
    private let newId: @Sendable () -> UUID
    private let sleep: @Sendable (Duration) async throws -> Void
    private let checkTimeout: @Sendable () async -> Void

    /// - Parameters:
    ///   - search: la lista del evento, para buscar y marcar a mano.
    ///   - profile: mis permisos (de la entrada): de ahí salen mi Entrada, mi nombre y las llaves.
    ///   - refreshProfile: vuelve a pedir mis permisos (un código con una llave que no tengo); `true` si el servidor
    ///     contestó.
    ///   - permissionTime: la hora que cuenta para mis permisos, la misma de la entrada (`StaffEntryViewModel`).
    ///   - isOnline: si hay red ahora (para `offline` y para revisar en el servidor).
    ///   - newId: el `clientId` de cada entrada; las pruebas lo fijan.
    ///   - checkTimeout: cuánto se espera al revisar en el servidor (termina cuando se acaba el tiempo).
    ///   - clock: qué tan atrasado o adelantado va el reloj del teléfono contra el del servidor.
    public init(
        eventId: String,
        search: RosterViewModel,
        repository: any StaffRepository,
        rosters: OfflineRosters,
        scans: ScanQueue,
        session: any SessionStatus,
        profile: @escaping @MainActor () -> StaffProfile?,
        refreshProfile: @escaping @MainActor () async -> Bool,
        permissionTime: @escaping @MainActor () -> Date,
        crypto: any TicketCrypto,
        isOnline: @escaping @MainActor () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() },
        newId: @escaping @Sendable () -> UUID = { UUID() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        checkTimeout: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(8)) },
        clock: ServerClock? = nil
    ) {
        self.clock = clock
        self.eventId = eventId
        self.search = search
        self.repository = repository
        self.rosters = rosters
        self.scans = scans
        self.session = session
        self.profile = profile
        self.refreshProfile = refreshProfile
        sharedTime = permissionTime
        self.crypto = crypto
        self.isOnline = isOnline
        self.now = now
        self.newId = newId
        self.sleep = sleep
        self.checkTimeout = checkTimeout
    }

    // MARK: - Lo que se muestra

    private var event: StaffEvent? { profile()?.event(eventId) }

    /// «El reloj de este teléfono va 5 min atrasado: ajústalo.», si pasa de 2 minutos (`ServerClock`). La hora que se
    /// manda con cada entrada es la del teléfono: no se corrige.
    public var clockNotice: String? {
        clock?.notice
    }

    public var title: String { event?.title.localized ?? "Escanear" }

    /// La hora contra la que se miden mis permisos y el turno: la de la entrada de Servidores (nunca antes de la más
    /// tarde que ya se vio, y se guarda con mis permisos). Las entradas llevan la del teléfono tal cual.
    private func permissionTime() -> Date {
        max(now(), sharedTime())
    }

    /// Mis permisos de Entrada vigentes en el evento.
    private var grants: [StaffGrant] { event?.grants(.checkin, at: permissionTime()) ?? [] }

    private var isCurrent: Bool { loadedGeneration == session.generation && session.isSignedIn }

    public var stage: Stage {
        guard isCurrent else { return .loading }
        guard !grants.isEmpty else { return .noPermission }
        guard currentRoster != nil else { return .noRoster }
        guard let rules else { return .noRules }
        guard rules.checkinMode != .unknown else { return .needsUpdate }
        guard !choosingShift, let shift, isValid(shift, rules) else { return .choosingShift }
        return .scanning
    }

    /// Por qué hay que volver a elegir el turno: cambió la fecha (sin función) o terminó su función. `nil` si no es eso.
    public var shiftNotice: String? {
        guard let shift, let rules else { return nil }
        return expiry(shift, rules)
    }

    /// La huella de mi Entrada ahora; `nil` sin Entrada.
    private var scope: String? {
        let date = permissionTime()
        guard let event, event.canCheckIn(at: date) else { return nil }
        return event.checkinScope(at: date)
    }

    /// La lista guardada, si es de mis permisos de ahora.
    private var currentRoster: StoredRoster? {
        guard let roster, let scope, roster.scope == scope else { return nil }
        return roster
    }

    /// Cambia con la sesión, con mis permisos, con cada entrada o respuesta y cuando otra pantalla guarda la lista: se
    /// vuelve a leer.
    public var refreshKey: String {
        "\(session.generation)|\(scope ?? "-")#\(rosters.version(of: eventId))#\(scans.version)"
    }

    /// Cuántas entradas de este evento no ha registrado la API (pendientes o retenidas).
    public var pendingCount: Int {
        _ = scans.version
        return scans.pendingCount(eventId: eventId)
    }

    /// Hay entradas en un archivo que esta versión no pudo leer: no se dice «Todo subido».
    public var setAsideNotice: String? {
        _ = scans.version
        return scans.hasSetAside ? ScanText.setAside : nil
    }

    /// «Puerta 1 · Función 6:00 p.m. · Sábado 12 de diciembre».
    public var shiftSummary: String? {
        guard let shift, let rules else { return nil }
        var parts: [String] = []
        if let point = shift.point { parts.append(point) }
        let session = shift.sessionId.flatMap(rules.session)
        if let session {
            parts.append("Función \(Fmt.time(session.startsAt))" + (session.title.map { " · \($0.localized)" } ?? ""))
        }
        // Con función, el día es el de la función (pasada la medianoche sigue siendo ese).
        if let day = rules.day(at: session?.startsAt ?? now()) {
            parts.append(StaffText.dayInSentence(day.date).capitalizedFirst)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Las funciones del evento que se conocen (para nombrar la de un registro).
    public var sessions: [StaffSession] { rules?.sessions ?? [] }

    /// Los puntos del evento, para elegir.
    public var pointOptions: [String] { rules?.points ?? [] }

    /// Las funciones de hoy dentro de mi alcance (y las de ayer que siguen abiertas), para elegir.
    public var sessionOptions: [StaffSession] {
        guard let rules else { return [] }
        let grants = grants
        return rules.sessions(on: permissionTime()).filter { session in
            grants.contains { $0.isEventWide || $0.sessionId == session.id || ($0.dayId != nil && $0.dayId == session.dayId) }
        }
    }

    /// Hay que elegir función para escanear.
    public var needsSession: Bool {
        guard let rules else { return false }
        return ScanShift.needsSession(rules, grants: grants)
    }

    /// Se puede empezar con lo elegido.
    public var canStartShift: Bool {
        guard rules != nil else { return false }
        if !pointOptions.isEmpty, draftPoint == nil { return false }
        if needsSession, draftSession == nil { return false }
        return true
    }

    /// «Lista de hace 12 min».
    public func rosterAge(at date: Date) -> String? {
        RosterText.age(currentRoster, at: date)
    }

    /// Sin red, que la lista es vieja, que no se pudo actualizar.
    public func rosterNotice(at date: Date) -> RosterNotice? {
        RosterText.notice(
            roster: currentRoster, status: syncStatus, isSyncing: isSyncing, downloading: rosters.downloading(eventId: eventId),
            renewing: rosters.needsRenewal(eventId: eventId), at: date
        )
    }

    // MARK: - Cargar

    /// Al abrir: lo guardado de inmediato (reglas, turno, lista y lo marcado aquí), y con red las reglas y la lista
    /// completa. Una vez por sesión: volver de otra pantalla no lo repite.
    public func open() async {
        guard session.isSignedIn, openedGeneration != session.generation else { return }
        let generation = session.generation
        openedGeneration = generation
        let setup = await scans.setup(eventId: eventId)
        guard session.generation == generation else { return }
        rules = setup.rules ?? rules
        shift = setup.shift
        draftPoint = shift?.point
        draftSession = openSession(of: shift)
        await refresh()
        loadedGeneration = generation
        await admitPending()
        async let loadingRules: Void = loadRules()
        async let syncing: Void = sync(full: true)
        _ = await (loadingRules, syncing)
        await admitPending()
    }

    /// Vuelve a leer la lista guardada y lo marcado aquí (otra pantalla actualizó la lista, llegó una respuesta).
    public func refresh() async {
        guard session.isSignedIn, let scope else { return }
        let generation = session.generation
        let saved = await rosters.saved(eventId: eventId, scope: scope)
        let mine = await scans.marked(eventId: eventId)
        guard session.generation == generation else { return }
        roster = saved ?? (roster?.scope == scope ? roster : nil)
        marked = mine
        updateArrivals()
    }

    /// Las reglas del evento: el evento entero dentro de mi alcance (`staffEvent`, todos sus días y funciones), guardadas
    /// para escanear sin red. Con red se vuelven a pedir.
    public func loadRules() async {
        guard event != nil, session.isSignedIn else { return }
        let generation = session.generation
        var assignments: [StaffAssignment] = []
        do {
            assignments = [try await repository.event(id: eventId)]
        } catch {
            guard session.generation == generation else { return }
            if rules == nil {
                rulesProblem = AppError(error).code == "not_found"
                    ? "Este evento ya no está publicado."
                    : StaffText.failure(AppError(error), doing: "traer las reglas del evento")
            }
            return
        }
        guard session.generation == generation else { return }
        guard let loaded = DoorRules(eventId: eventId, assignments: assignments) else {
            if rules == nil { rulesProblem = "Hoy no tienes un permiso que alcance este evento." }
            return
        }
        rulesProblem = nil
        rules = loaded
        await scans.save(rules: loaded)
        updateArrivals()
    }

    /// Baja o actualiza la lista (completa al abrir el turno).
    public func sync(full: Bool = false) async {
        guard let scope, session.isSignedIn, let profile = profile() else { return }
        let generation = session.generation
        isSyncing = true
        defer { isSyncing = false }
        let result = await rosters.sync(eventId: eventId, scope: scope, keys: profile.ticketKeys, full: full)
        guard session.generation == generation, result.status != .sessionChanged else { return }
        syncStatus = result.status
        if let fresh = result.roster { roster = fresh }
        if result.status == .noPermission { roster = nil }
        updateArrivals()
    }

    /// Con el escáner a la vista: la lista se actualiza cada tanto y lo pendiente se sube. Termina al cancelarse.
    public func keepSynced() async {
        while !Task.isCancelled {
            do {
                try await sleep(Self.syncEvery)
            } catch {
                return
            }
            restartExpiredShift()
            await sync()
            if isOnline() { _ = await scans.upload(eventId: eventId) }
        }
    }

    // MARK: - El turno

    /// Empieza el turno de hoy con lo elegido; queda guardado.
    public func startShift() async {
        guard canStartShift else { return }
        let chosen = ScanShift(point: draftPoint, sessionId: needsSession ? draftSession : nil, day: CalendarDay(permissionTime()))
        shift = chosen
        choosingShift = false
        await scans.save(shift: chosen, eventId: eventId)
        updateArrivals()
        await admitPending()
    }

    /// «Marcar entrada ahora» después de vender en taquilla: el registro vendido pasa por la puerta a mano (las mismas
    /// reglas y la misma cola), en cuanto haya turno. Si todavía hay que elegir dónde se escanea, se marca al empezar.
    /// Una vez por venta: volver al escáner (del historial, de un registro) no lo repite.
    public func admit(_ registration: RosterRegistration) async {
        guard admitted.insert(registration.id).inserted else { return }
        admitting = registration
        await admitPending()
    }

    private func admitPending() async {
        guard let registration = admitting, stage == .scanning, !isBusy else { return }
        admitting = nil
        await manual(registration)
    }

    /// «Cambiar»: volver a elegir punto y función (explícito, a medio turno).
    public func changeShift() {
        draftPoint = shift?.point
        draftSession = openSession(of: shift)
        choosingShift = true
        dismiss()
    }

    /// «Terminar turno»: sube lo pendiente y olvida el turno. Regresa cuántas entradas siguen sin registrar (para avisar).
    public func endShift() async -> Int {
        if isOnline() { _ = await scans.upload(eventId: eventId) }
        shift = nil
        await scans.save(shift: nil, eventId: eventId)
        return scans.pendingCount(eventId: eventId)
    }

    // MARK: - Escanear

    /// La cámara leyó un código.
    public func scanned(_ text: String) async {
        let at = now()
        if let quiet, quiet.text == text, at < quiet.until {
            // Acaba de tener resultado y sigue frente a la cámara.
            lastRead = (text, at)
            return
        }
        if let last = lastRead, last.text == text, at.timeIntervalSince(last.at) < Self.debounce {
            // El mismo código sigue frente a la cámara: es el mismo escaneo.
            lastRead = (text, at)
            return
        }
        // El turno ya no sirve (cambió la fecha, terminó su función): se dice y se vuelve a elegir, no se deja de leer
        // en silencio.
        restartExpiredShift()
        // Ocupado o tapado: no se lee, y tampoco cuenta para el antirrebote (se lee en cuanto se pueda).
        guard isOnScreen, result == nil, !isBusy, stage == .scanning else { return }
        lastRead = (text, at)
        isBusy = true
        defer { isBusy = false }
        await check(text, at: at)
    }

    /// Elegido en la búsqueda: marcar a mano a las personas de un registro (las que pueden entrar, por omisión). Todas
    /// van a la puerta, como las mandaría la API: un registro cancelado dice «Registro cancelado».
    public func manual(_ registration: RosterRegistration) async {
        restartExpiredShift()
        guard stage == .scanning, !isBusy, let door = door() else { return }
        isBusy = true
        defer { isBusy = false }
        shownCode = nil
        let decision = door.check(registration, attendeeIds: registration.attendees.map(\.id), at: now())
        await present(decision, generation: session.generation, immediate: false, reach: isOnline() ? .checked : .offline)
    }

    /// «Registrar entrada de N»: marca a las elegidas.
    public func confirm() async {
        guard let decision, result?.kind == .choose else { return }
        let people = decision.admissible.filter { selection.contains($0.id) }
        guard !people.isEmpty else { return }
        await record(decision, people: people, generation: session.generation)
    }

    /// «Dejar de esperar» mientras se revisa en el servidor.
    public func stopChecking() {
        stopWaiting?.yield(false)
    }

    /// Cierra el resultado: se puede leer otro código. El mismo no vuelve a contar hasta pasados 10 s.
    public func dismiss() {
        if let shownCode, result != nil {
            quiet = (shownCode, now().addingTimeInterval(Self.quietAfterResult))
        }
        paidRegistration = nil
        result = nil
        decision = nil
        selection = []
        shownCode = nil
    }

    // MARK: - Privado

    private func isValid(_ shift: ScanShift, _ rules: DoorRules) -> Bool {
        guard expiry(shift, rules) == nil else { return false }
        if !rules.points.isEmpty, shift.point.map(rules.points.contains) != true { return false }
        if ScanShift.needsSession(rules, grants: grants) {
            guard let sessionId = shift.sessionId, rules.session(sessionId) != nil else { return false }
        }
        return true
    }

    /// Por qué el turno ya no sirve por la hora. Con función, es de esa función: sirve mientras no termine, aunque cambie
    /// la fecha. Sin función, es de una fecha (la de la iglesia).
    private func expiry(_ shift: ScanShift, _ rules: DoorRules) -> String? {
        let date = permissionTime()
        if let sessionId = shift.sessionId, let session = rules.session(sessionId) {
            return date <= DoorRules.closing(of: session) ? nil : Self.sessionEnded
        }
        return shift.day == CalendarDay(date) ? nil : Self.dateChanged
    }

    /// La función del turno, si sigue abierta (para proponerla al volver a elegir).
    private func openSession(of shift: ScanShift?) -> String? {
        guard let shift, let sessionId = shift.sessionId, let session = rules?.session(sessionId) else { return nil }
        return permissionTime() <= DoorRules.closing(of: session) ? sessionId : nil
    }

    /// Si el turno guardado ya no sirve por la hora, se vuelve a elegir a la vista (con `shiftNotice`), sin quedarse en
    /// un escáner que ya no lee.
    private func restartExpiredShift() {
        guard isCurrent, !choosingShift, let shift, let rules, expiry(shift, rules) != nil else { return }
        changeShift()
    }

    /// La puerta de ahora: reglas, turno, mis permisos, la lista y lo marcado aquí.
    private func door() -> Door? {
        guard let rules, let shift, let roster = currentRoster else { return nil }
        return Door(rules: rules, shift: shift, grants: grants, roster: roster, marked: marked)
    }

    private func verifier() -> TicketVerifier {
        TicketVerifier(keys: profile()?.ticketKeys ?? [], crypto: crypto)
    }

    private func check(_ text: String, at scannedAt: Date) async {
        guard let door = door() else { return }
        let generation = session.generation
        shownCode = text
        var decision = door.check(verifier().check(text), at: scannedAt)
        var reach: DoorText.Reach = isOnline() ? .checked : .offline
        let unverifiable: Bool = if case .unverifiable = decision.verdict { true } else { false }
        if reach == .checked, decision.verdict == .notInRoster || unverifiable {
            // Con red, una segunda oportunidad, con tope: la lista al día (o mis permisos, por una llave nueva).
            result = Result(
                kind: .checking, tone: .caution, title: "Revisando en el servidor…", subtitle: nil, detail: nil,
                people: [], credentials: nil, registration: nil, offersSearch: true
            )
            profileAnswered = false
            let arrived = await waitForServer {
                if unverifiable { self.profileAnswered = await self.refreshProfile() } else { await self.sync() }
                await self.refresh()
            }
            guard session.generation == generation, let fresh = self.door() else {
                result = nil
                return
            }
            decision = fresh.check(verifier().check(text), at: scannedAt)
            if !arrived {
                reach = .timedOut
            } else if case .unverifiable = decision.verdict {
                if profileAnswered {
                    // El servidor contestó mis permisos y no trae esa llave: no es de Amistad, el código es falso.
                    decision = fresh.check(.forged, at: scannedAt)
                } else {
                    // El servidor no contestó (sin red, falló): no se sabe. Se busca a mano.
                    reach = .timedOut
                }
            }
        }
        await present(decision, generation: generation, immediate: true, reach: reach)
    }

    /// Hace `work` hasta que termina, se acaba el tiempo o se deja de esperar. `true` si terminó.
    private func waitForServer(_ work: @escaping @MainActor () async -> Void) async -> Bool {
        let (stream, input) = AsyncStream<Bool>.makeStream()
        stopWaiting = input
        let worker = Task { @MainActor in
            await work()
            input.yield(true)
        }
        let timeout = checkTimeout
        let timer = Task {
            await timeout()
            input.yield(false)
        }
        var answers = stream.makeAsyncIterator()
        let arrived = await answers.next() ?? false
        input.finish()
        stopWaiting = nil
        timer.cancel()
        _ = worker
        return arrived
    }

    /// Muestra lo que decidió la puerta. Con un pase o un registro de una persona que puede pasar, la entrada se marca
    /// ya (`immediate`); con varias, se elige.
    private func present(_ decision: DoorDecision, generation: Int, immediate: Bool, reach: DoorText.Reach) async {
        guard session.generation == generation else { return }
        self.decision = decision
        // Sin red al escanear, o el servidor no contestó a tiempo: se decidió sin él. Se guarda así con la entrada, aunque
        // se confirme o se suba después, ya con red.
        decidedOffline = reach.decidedWithoutServer
        let admissible = decision.admissible
        if decision.verdict == .admit, immediate, decision.ticket?.kind == .pass || decision.people.count == 1 {
            await record(decision, people: admissible, generation: generation)
            return
        }
        if decision.verdict == .admit {
            selection = Set(admissible.map(\.id))
            result = DoorText.choose(decision)
            emit(passes: true)
            return
        }
        var verdict = DoorText.verdict(decision, reach: reach)
        if case .paymentPending(let due) = decision.verdict, let registration = decision.registration, canCollect(registration) {
            verdict.collectCents = due
        }
        result = verdict
        emit(passes: decision.verdict == .reentry)
    }

    // MARK: - Cobrar lo que falta

    /// Puedo cobrarle a ese registro aquí: con Taquilla que lo alcanza y con red (cobrar es solo con red).
    private func canCollect(_ registration: RosterRegistration) -> Bool {
        guard isOnline(), let event else { return false }
        let day = registration.sessionId.flatMap { rules?.session($0)?.dayId }
        return event.canCollect(sessionId: registration.sessionId, sessionDayId: day, at: permissionTime())
    }

    /// El día de la función de un registro, si se sabe (para el alcance de Taquilla).
    public func sessionDay(of registration: RosterRegistration) -> String? {
        registration.sessionId.flatMap { rules?.session($0)?.dayId }
    }

    /// «Cobrar $250» en el resultado «Falta pagar»: el registro a cobrar. Se recuerda (con su código, si se escaneó) para
    /// marcar la entrada en cuanto quede pagado.
    public func startCollecting() -> RosterRegistration? {
        guard let result, result.collectCents != nil, let registration = decision?.registration else { return nil }
        collecting = (registration.id, decision?.ticketCode)
        return registration
    }

    /// Terminó el cobro. Si quedó pagado, se regresa a marcar la entrada a mano, por las personas del registro. La
    /// respuesta del pago trae el registro con sus boletos activos y ya dejó al día la lista guardada; si no los trae
    /// (`limited`, o un registro que la lista no tenía), se actualiza la lista (con tope, y se puede dejar de esperar).
    /// Mientras tanto se dice «Pagado. Actualizando la lista…»; si no llegó a tiempo, «Reintentar». Nunca un «No pasa» a
    /// quien acaba de pagar.
    public func finishedCollecting(paid: Bool) async {
        guard let collecting else { return }
        self.collecting = nil
        dismiss()
        guard paid else { return }
        let name = currentRoster?.registrations.first { $0.id == collecting.registrationId }?.contactName ?? ""
        paidRegistration = (collecting.registrationId, name)
        await admitPaid()
    }

    /// «Reintentar»: vuelve a pedir la lista para marcar la entrada de quien acaba de pagar.
    public func retryAdmitPaid() async {
        await admitPaid()
    }

    private func admitPaid() async {
        guard let paid = paidRegistration, stage == .scanning, !isBusy else { return }
        let generation = session.generation
        // La lista guardada ya puede tenerlo pagado (la respuesta del cobro): sin esperar al servidor.
        await refresh()
        guard session.generation == generation, paidRegistration?.id == paid.id else { return }
        if let listed = currentRoster?.registrations.first(where: { $0.id == paid.id }), listed.tickets.contains(where: { $0.status == .active }) {
            paidRegistration = nil
            result = nil
            await manual(listed)
            return
        }
        isBusy = true
        result = DoorText.paid(name: paid.name, updating: true)
        let arrived = await waitForServer {
            await self.sync()
            await self.refresh()
        }
        isBusy = false
        guard session.generation == generation, paidRegistration?.id == paid.id else { return }
        let fresh = currentRoster?.registrations.first { $0.id == paid.id }
        guard arrived, let fresh, fresh.tickets.contains(where: { $0.status == .active }) else {
            result = DoorText.paid(name: paid.name, updating: false)
            return
        }
        paidRegistration = nil
        result = nil
        await manual(fresh)
    }

    /// Escribe la entrada en el teléfono y, solo si quedó escrita, dice «pasa». Luego la sube si hay red.
    ///
    /// `offline` es lo que se decidió al escanear (`decidedOffline`), no la red de ahora. Un grupo de más de
    /// `DoorScan.peoplePerScan` personas va en varias entradas con el mismo código y la misma hora, escritas de una vez.
    private func record(_ decision: DoorDecision, people: [DoorPerson], generation: Int) async {
        guard !isRecording, let registration = decision.registration, let target = decision.target, session.generation == generation else {
            return
        }
        isRecording = true
        let online = isOnline()
        let groups = stride(from: 0, to: people.count, by: DoorScan.peoplePerScan).map {
            Array(people[$0 ..< min($0 + DoorScan.peoplePerScan, people.count)])
        }
        let entries = groups.map { group in
            DoorScan(
                id: newId().uuidString.lowercased(),
                eventId: eventId,
                ticketCode: decision.ticketCode,
                byHand: decision.ticketCode == nil,
                people: group.map { DoorScan.Person(id: $0.id, name: $0.name, credentials: $0.credentials) },
                scannedAt: decision.scannedAt,
                point: shift?.point,
                sessionId: shift?.sessionId,
                offline: decidedOffline,
                registrationId: registration.id,
                contactName: registration.contactName,
                target: target,
                scannedBy: profile()?.name ?? ""
            )
        }
        let saved = await scans.record(entries)
        isRecording = false
        guard session.generation == generation, let scan = entries.first else { return }
        if saved {
            marked += people.map {
                KnownCheckin(attendeeId: $0.id, target: target, scannedAt: scan.scannedAt, scannedBy: scan.scannedBy, isMine: true)
            }
            updateArrivals()
            result = DoorText.entered(decision, people: people, offline: !online)
            emit(passes: true)
            if online { _ = await scans.upload(eventId: eventId) }
        } else {
            result = DoorText.notSaved(decision)
            emit(passes: false)
        }
    }

    private func emit(passes: Bool) {
        signals += 1
        signal = Signal(id: signals, passes: passes)
    }

    /// «Ya entraron 86 de 240»: las personas con lugar y, de ellas, las que ya tienen la entrada que cuenta ahora.
    private func updateArrivals() {
        guard let rules, let shift, let roster = currentRoster else {
            arrivals = nil
            return
        }
        let date = now()
        let day = rules.day(at: date)
        let registrations = roster.registrations.filter { registration in
            rules.checkinMode != .perSession || registration.sessionId == nil || registration.sessionId == shift.sessionId
        }
        let known = Door(rules: rules, shift: shift, grants: grants, roster: roster, marked: marked).known
        var inside = Set<String>()
        for checkin in known {
            switch rules.checkinMode {
            case .perSession where checkin.target.sessionId != nil && checkin.target.sessionId == shift.sessionId,
                 .perDay where checkin.target.dayId != nil && checkin.target.dayId == day?.id,
                 .singleUse where checkin.target.sessionId == nil && checkin.target.dayId == nil:
                inside.insert(checkin.attendeeId)
            default:
                break
            }
        }
        let people = registrations.flatMap { $0.attendees.filter(\.isActive).map(\.id) }
        arrivals = Arrivals(
            title: rules.checkinMode == .perDay ? "Llegaron hoy" : "Ya entraron",
            entered: people.filter(inside.contains).count,
            total: people.count
        )
    }
}

extension String {
    /// La primera letra en mayúscula.
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
