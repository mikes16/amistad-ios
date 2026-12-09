import AmistadCore
import Foundation
import Observation

/// La entrada de Servidores. Tres estados:
///
/// - **Sin sesión:** pide entrar (los botones los pone la app, que es la que sabe de «Iniciar sesión»).
/// - **Con sesión y sin permisos:** lo explica, ofrece «Pedir acceso» (`staffRequestAccess`, sin evento) y muestra
///   mis solicitudes (pendiente, aprobada, rechazada, cancelada), con «Revisar de nuevo» y «Entrar con otra cuenta».
/// - **Con permisos:** la app (Hoy, Eventos, Yo).
///
/// Mis permisos (`staffMe`) se vuelven a pedir al abrir, al cambiar la sesión, al volver al frente, al volver la red y
/// al jalar para refrescar. Una sola petición a la vez por sesión: las que se piden mientras tanto se juntan a ella y,
/// al terminar, se pide una vez más; así una respuesta vieja nunca pisa una más nueva. Cada respuesta se guarda en el
/// teléfono (`OfflineProfile`). Si el servidor no contesta (sin red, una falla del servidor, mantenimiento; no si la
/// sesión terminó), se sigue con lo último que contestó en esta sesión o, al arrancar, con lo guardado, y se dice
/// («Sin conexión · permisos de hace 3 h»); sin nada, el error. Lo guardado deja de servir a los 7 días sin
/// respuesta: se pide conexión y se borran las listas.
///
/// **La hora que cuenta** es la del teléfono, pero nunca antes de la más tarde que ya se vio con estos permisos (la de
/// la respuesta, o una posterior, también guardada): un reloj movido hacia atrás no revive un permiso vencido ni
/// rejuvenece lo guardado.
///
/// **Qué se borra.** Si el servidor contestó, las listas guardadas de los eventos donde ya no tengo Entrada
/// (`OfflineRosters.keep(only:)`). Si no contestó, solo las de una Entrada vencida hace más de 24 h según el teléfono
/// (`forget(_:)`): un reloj adelantado unos minutos no borra en la puerta la lista de un permiso vigente. Un permiso
/// vencido según el reloj del teléfono deja de mostrarse en el momento, con o sin red; uno que el servidor da por
/// vigente aunque el teléfono ya lo vea vencido (va adelantado) cuenta hasta la siguiente respuesta.
///
/// Lo que llega con otra sesión no se muestra.
@MainActor
@Observable
public final class StaffEntryViewModel {
    /// Qué se ve.
    public enum Stage: Equatable, Sendable {
        case signedOut
        case loading
        /// Con sesión, sin ningún permiso vigente.
        case noAccess
        /// Con permisos: la app.
        case ready
        case failed(AppError)
    }

    /// De dónde salieron los permisos que se ven.
    public enum Source: Equatable, Sendable {
        /// Los acaba de contestar el servidor.
        case server
        /// El servidor no contestó: los guardados, de esa hora.
        case saved(at: Date)
    }

    /// Una solicitud mía, como se muestra.
    public struct RequestRow: Identifiable, Equatable, Sendable {
        public let id: String
        /// «Entrar a Servidores» o «Entrada en Obra de Navidad».
        public let title: String
        /// «Pendiente», «Aprobada»…
        public let status: String
        /// «Pedida el sábado 12 de diciembre».
        public let detail: String
        public let isPending: Bool
    }

    /// Mis permisos, si son de esta sesión; si no, cuenta como cargando.
    public var state: ViewState<StaffProfile> {
        guard session.isSignedIn, loadedGeneration == session.generation else { return .loading }
        return loadedState
    }

    /// De dónde salieron los permisos que se ven (de esta sesión).
    public var source: Source? {
        guard session.isSignedIn, loadedGeneration == session.generation, loadedState.value != nil else { return nil }
        return loadedSource
    }

    /// El correo de la cuenta con la que entré (para «Entrar con otra cuenta»), si se pudo saber.
    public var email: String? {
        loadedGeneration == session.generation ? loadedEmail : nil
    }

    public private(set) var isRechecking = false
    public private(set) var isRequesting = false
    /// «Solicitud enviada…», después de pedir acceso.
    public private(set) var requestNotice: String?
    /// Por qué no se pudo pedir acceso.
    public private(set) var requestProblem: String?

    private var loadedState: ViewState<StaffProfile> = .loading
    private var loadedSource: Source = .server
    /// Por qué no contestó el servidor la última vez (sin red, mantenimiento, versión…).
    private var noAnswerReason: AppError.Reason?
    private var loadedEmail: String?
    private var loadedGeneration: Int?
    /// Cuándo contestó el servidor lo que se ve, en esta sesión.
    private var answeredAt: Date?
    /// La hora más tarde que se vio en esta sesión con estos permisos (también desde el escáner: `permissionTime()`).
    @ObservationIgnored private var latest: Date?
    /// Cuántas veces contestó el servidor mis permisos en esta sesión (para saber si una petición llegó).
    @ObservationIgnored private var serverAnswers = 0
    /// Lo guardado ya no sirve: más de 7 días sin respuesta del servidor.
    private var savedTooOld = false
    /// La carga en camino (una por sesión) y si se pidió otra mientras tanto.
    private var loading: Task<Void, Never>?
    private var loadingGeneration: Int?
    private var loadAgain = false
    private let repository: any StaffRepository
    private let account: (any StaffAccountRepository)?
    private let session: any StaffAccountSession
    private let rosters: OfflineRosters
    private let savedProfile: OfflineProfile?
    private let now: @Sendable () -> Date
    /// Cuántas entradas marcadas de esta cuenta faltan por subir.
    private let unsentScans: @MainActor () -> Int
    /// En cuántos eventos tiene esta cuenta un cobro en puerta sin confirmar.
    private let unconfirmedCharges: @MainActor () -> Int
    /// El servidor contestó mis permisos (y a qué hora): lo retenido por permiso puede volver a subirse.
    private let serverAnswered: @MainActor (StaffProfile, Date) async -> Void
    /// Qué tan atrasado o adelantado va el reloj del teléfono: cada respuesta de `staffMe` trae la hora del servidor.
    private let serverClock: ServerClock?

    /// Sin respuesta del servidor, las listas de una Entrada vencida hace más de esto (según el teléfono) se borran.
    public static let lapsedListsLast: TimeInterval = 24 * 60 * 60
    /// Sin respuesta del servidor, lo guardado sirve para entrar hasta esto después de la última respuesta.
    public static let savedProfileLasts: TimeInterval = 7 * 24 * 60 * 60

    /// - Parameters:
    ///   - account: mi cuenta, para decir con cuál entré; sin ella no se dice el correo.
    ///   - rosters: las listas guardadas: se borran las de eventos donde ya no tengo Entrada.
    ///   - savedProfile: mis permisos guardados, para entrar sin red; sin él, sin red se ve el error.
    ///   - serverClock: donde se anota la hora del servidor de cada respuesta, contra la del teléfono (`now`).
    public init(
        repository: any StaffRepository,
        account: (any StaffAccountRepository)? = nil,
        session: any StaffAccountSession,
        rosters: OfflineRosters,
        savedProfile: OfflineProfile? = nil,
        unsentScans: @escaping @MainActor () -> Int = { 0 },
        unconfirmedCharges: @escaping @MainActor () -> Int = { 0 },
        serverAnswered: @escaping @MainActor (StaffProfile, Date) async -> Void = { _, _ in },
        serverClock: ServerClock? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.account = account
        self.session = session
        self.rosters = rosters
        self.savedProfile = savedProfile
        self.unsentScans = unsentScans
        self.unconfirmedCharges = unconfirmedCharges
        self.serverAnswered = serverAnswered
        self.serverClock = serverClock
        self.now = now
    }

    /// Antes de salir: si esta cuenta tiene entradas marcadas sin subir (no se borran; se suben cuando vuelva) o cobros
    /// en puerta sin confirmar (tampoco se borran).
    public var unsentNotice: String? {
        let parts = [ScanText.unsentBeforeSignOut(unsentScans()), ChargeText.unconfirmedBeforeSignOut(unconfirmedCharges())].compactMap { $0 }
        return parts.isEmpty ? nil : Sentences.join(parts)
    }

    public var isSignedIn: Bool { session.isSignedIn }

    /// Cambia con cada entrada y cada salida: la pantalla vuelve a cargar.
    public var sessionGeneration: Int { session.generation }

    /// Se está cerrando la sesión: los botones muestran que trabaja.
    public var isSigningOut: Bool { session.isSigningOut }

    public var stage: Stage {
        guard session.isSignedIn else { return .signedOut }
        switch state {
        case .loading, .empty:
            return .loading
        case .failed(let error):
            return .failed(error)
        case .loaded(let profile):
            return profile.hasAccess(at: clock()) ? .ready : .noAccess
        }
    }

    /// La hora que cuenta: la del teléfono, nunca antes de la más tarde que ya se vio con estos permisos.
    private func clock() -> Date {
        max(now(), latest ?? .distantPast)
    }

    /// La hora que cuenta, para otras pantallas que miden mis permisos (el escáner): la misma de la entrada, y se anota
    /// como vista (al irse la app al fondo se guarda con lo guardado, `noteTime()`). Así un escáner que se vuelve a
    /// abrir con el reloj atrasado no revive una Entrada vencida.
    public func permissionTime() -> Date {
        let date = clock()
        if session.isSignedIn, date > (latest ?? .distantPast) { latest = date }
        return date
    }

    /// Vuelve a pedir mis permisos al servidor (como «Revisar de nuevo»). `true` si el servidor contestó: entonces lo
    /// que no traiga es que no lo da (una llave de boleto, por ejemplo).
    public func askServer() async -> Bool {
        let before = serverAnswers
        await load()
        return serverAnswers > before
    }

    /// El texto del error: si lo guardado ya no sirve, lo dice.
    public var failureMessage: String? {
        guard case .failed(let error) = stage else { return nil }
        return savedTooOld
            ? "Hace más de 7 días que no podemos revisar tus permisos. Conéctate para seguir."
            : error.message
    }

    /// Sin permisos vigentes, pero sin haber podido preguntarle al servidor: se dice y se ofrece reintentar.
    public var noAccessOfflineNotice: String? {
        guard stage == .noAccess, case .saved? = source else { return nil }
        return "Sin conexión: no pudimos revisar tus permisos."
    }

    /// Mis permisos, con acceso y de esta sesión. Lo usan Hoy, Eventos y la pantalla de un evento.
    public var profile: StaffProfile? {
        stage == .ready ? state.value : nil
    }

    /// «Sin conexión · permisos de hace 3 h», si se entró con lo guardado. Con mantenimiento o versión obligatoria el
    /// aviso de la compuerta dice qué pasa; aquí solo de cuándo son los permisos.
    public var offlineNotice: String? {
        guard case .saved(let date)? = source else { return nil }
        let age = StaffText.age(of: date, now: clock())
        switch noAnswerReason {
        case .maintenance?, .updateRequired?: return "Permisos guardados de \(age)"
        default: return "Sin conexión · permisos de \(age)"
        }
    }

    /// Mi nombre, o «Tu cuenta» si no lo tengo.
    public var name: String {
        let name = state.value?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? "Tu cuenta" : name
    }

    /// Mis solicitudes, la más nueva primero (como las da la API).
    public var requests: [RequestRow] {
        (state.value?.accessRequests ?? []).map { request in
            let title: String
            if let eventTitle = request.eventTitle?.localized, !eventTitle.isEmpty {
                title = request.permission.map { "\($0.title) en \(eventTitle)" } ?? eventTitle
            } else {
                title = request.permission.map { "\($0.title) en Servidores" } ?? "Entrar a Servidores"
            }
            return RequestRow(
                id: request.id,
                title: title,
                status: request.status.title,
                detail: "Pedida el \(StaffText.dayInSentence(CalendarDay(request.createdAt)))",
                isPending: request.status == .pending
            )
        }
    }

    /// Ya hay una solicitud pendiente para entrar (sin evento): no se ofrece pedir otra.
    public var hasPendingEntryRequest: Bool {
        state.value?.accessRequests.contains { $0.status == .pending && $0.eventId == nil && $0.permission == nil } ?? false
    }

    public var canRequestAccess: Bool {
        stage == .noAccess && !hasPendingEntryRequest && !isRequesting
    }

    /// Terminó el mantenimiento o se aceptó la versión (la compuerta se destapó): si lo que se ve no es lo que acaba de
    /// contestar el servidor (lo guardado, o un error), se vuelve a pedir. Lo que ya contestó el servidor se queda. Sin
    /// sesión no pide nada (`load` no pide sin sesión).
    public func serviceReopened() async {
        if source == .server, noAnswerReason == nil, state.value != nil { return }
        await load()
    }

    /// Al abrir, cada vez que cambia la sesión, al volver al frente, al volver la red y al jalar para refrescar. Si ya
    /// hay una en camino de esta sesión, se junta a ella y, al terminar, se pide una vez más; quien llama espera a esa.
    public func load() async {
        guard session.isSignedIn else {
            loadedState = .loading
            loadedGeneration = nil
            loadedEmail = nil
            return
        }
        let generation = session.generation
        if loadedGeneration != generation {
            loadedState = .loading
            loadedSource = .server
            loadedGeneration = generation
            loadedEmail = nil
            answeredAt = nil
            latest = nil
            savedTooOld = false
            requestNotice = nil
            requestProblem = nil
        }
        if let loading, loadingGeneration == generation {
            loadAgain = true
            await loading.value
            return
        }
        loadAgain = false
        let task = Task {
            while true {
                await loadOnce(generation: generation)
                // Lo que se pidió mientras iba esta (aunque fuera antes de salir la petición): una vez más.
                guard loadAgain, session.isSignedIn, session.generation == generation else { break }
                loadAgain = false
            }
            // En el mismo turno en que se decide no repetir: quien pida después empieza otra.
            if loadingGeneration == generation {
                loading = nil
                loadingGeneration = nil
            }
        }
        loading = task
        loadingGeneration = generation
        await task.value
    }

    /// Anota la hora (al irse la app al fondo): si después alguien atrasa el reloj, lo guardado no rejuvenece.
    public func noteTime() async {
        guard session.isSignedIn, loadedState.value != nil else { return }
        let date = clock()
        latest = date
        await savedProfile?.seen(at: date)
    }

    private func loadOnce(generation: Int) async {
        async let email = accountEmail()
        do {
            let sentAt = serverClock?.mark()
            let answer = try await repository.me()
            // Lo que tardó, con el reloj que no salta; la hora del teléfono tal cual (no la que no va hacia atrás): es la
            // que se mide.
            if let serverTime = answer.serverTime, let sentAt {
                serverClock?.noted(serverTime: serverTime, sentAt: sentAt, answeredAt: now())
            }
            let mail = await email
            // Una respuesta pedida con otra sesión (otra cuenta, o ninguna) se descarta.
            guard session.isSignedIn, session.generation == generation else { return }
            let date = clock()
            let profile = answer.confirmed(at: date)
            loadedState = .loaded(profile)
            loadedSource = .server
            noAnswerReason = nil
            serverAnswers += 1
            answeredAt = date
            latest = date
            savedTooOld = false
            if let mail { loadedEmail = mail }
            await savedProfile?.save(answer, at: date)
            await rosters.keep(only: profile.checkinEventIds(at: date))
            // Otros permisos de Entrada que los de la última bajada completa: la siguiente la baja completa.
            await rosters.permissionsAnswered(profile.checkinFingerprints(at: date))
            await serverAnswered(profile, date)
        } catch {
            _ = await email
            guard session.isSignedIn, session.generation == generation, !isCancellation(error) else { return }
            guard Self.serverDidNotAnswer(error) else {
                loadedState.fail(with: error)
                return
            }
            noAnswerReason = AppError(error).reason
            await continueWithoutAnswer(error, generation: generation)
        }
    }

    /// El servidor no contestó: sigue con lo último que contestó en esta sesión (con lo que dio por vigente) o, si no
    /// hay, con lo guardado, como lo contestó a esa hora. Pasados 7 días ya no sirve.
    private func continueWithoutAnswer(_ error: any Error, generation: Int) async {
        let known: (profile: StaffProfile, answeredAt: Date)
        if let current = loadedState.value, let answeredAt {
            known = (current, answeredAt)
        } else if let saved = await savedProfile?.saved() {
            guard session.isSignedIn, session.generation == generation else { return }
            latest = max(latest ?? saved.seenAt, saved.seenAt)
            answeredAt = saved.savedAt
            known = (saved.profile.confirmed(at: saved.savedAt), saved.savedAt)
        } else {
            loadedState.fail(with: error)
            return
        }
        let date = clock()
        latest = date
        guard date.timeIntervalSince(known.answeredAt) <= Self.savedProfileLasts else {
            // Demasiado sin respuesta: un permiso que el servidor quitó no sigue entrando sin red.
            savedTooOld = true
            loadedState = .failed(AppError(error))
            answeredAt = nil
            await rosters.keep(only: [])
            await savedProfile?.remove()
            return
        }
        let profile = known.profile.floored(at: date)
        loadedState = .loaded(profile)
        loadedSource = .saved(at: known.answeredAt)
        await savedProfile?.seen(at: date)
        await rosters.forget(profile.checkinLapsed(for: Self.lapsedListsLast, at: date))
    }

    /// El servidor no contestó mis permisos: sin red, una falla suya, mantenimiento o una versión que ya no acepta (las
    /// compuertas: lo que funciona sin red no se tapa, y se entra con lo guardado). No cuenta una respuesta que diga algo
    /// de mis permisos o de la sesión (la sesión terminó, otro código de la API).
    static func serverDidNotAnswer(_ error: any Error) -> Bool {
        let error = AppError(error)
        switch error.reason {
        case .offline, .maintenance, .updateRequired, .sessionUnverified:
            return true
        case .failed:
            return error.code == nil || error.code == "internal_error"
        case .unauthenticated:
            return false
        }
    }

    /// En Servidores, mantenimiento y versión obligatoria no tapan lo que funciona sin red: entrar con lo guardado, el
    /// turno, el escáner, la cola y el historial. Solo se tapa todo sin nada con qué trabajar (sin sesión, sin permisos,
    /// sin perfil guardado). La raíz lo pasa a la compuerta (`serviceGate(keepsWorking:)`).
    public var worksWithoutServer: Bool {
        stage == .ready
    }

    /// El correo de mi cuenta; `nil` si no se pudo saber (no detiene la entrada).
    private func accountEmail() async -> String? {
        guard let account else { return nil }
        return try? await account.me().email
    }

    /// Llegó una notificación de Servidores (permisos dados o quitados, una solicitud aprobada o «No se aprobó tu acceso
    /// a <evento>.»): mis permisos y el estado de mis solicitudes se vuelven a pedir. Las de otra app no cuentan.
    public func notificationArrived(_ push: PushDestination) async {
        guard push.kind == .staff, session.isSignedIn else { return }
        await load()
    }

    /// «Revisar de nuevo»: a lo mejor ya me dieron permisos.
    public func recheck() async {
        guard !isRechecking else { return }
        isRechecking = true
        defer { isRechecking = false }
        await load()
    }

    /// «Pedir acceso», sin evento. Si ya había una pendiente, la API regresa esa.
    public func requestAccess() async {
        guard canRequestAccess else { return }
        let generation = session.generation
        isRequesting = true
        requestProblem = nil
        defer { isRequesting = false }
        do {
            let request = try await repository.requestAccess(eventId: nil, permission: nil)
            guard session.generation == generation else { return }
            // Sobre lo que se ve ahora: mientras tanto pudieron llegar permisos nuevos.
            if let current = loadedState.value {
                loadedState = .loaded(current.adding(request))
            }
            requestNotice = "Solicitud enviada. Tu líder de equipo la revisa desde el panel; te avisamos cuando esté lista."
        } catch {
            guard session.generation == generation else { return }
            requestProblem = (error as? StaffRejected)?.message ?? StaffText.failure(AppError(error), doing: "enviar tu solicitud")
        }
    }

    /// «Entrar con otra cuenta» sin permisos, o «Cerrar sesión» mientras carga o si falló.
    public func signOut() async {
        await session.signOut()
        loadedState = .loading
        loadedGeneration = nil
        loadedEmail = nil
        answeredAt = nil
        latest = nil
    }
}
