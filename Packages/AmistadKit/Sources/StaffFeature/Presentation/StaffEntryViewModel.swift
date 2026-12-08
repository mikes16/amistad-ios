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
/// Mis permisos (`staffMe`) se vuelven a pedir al abrir, al cambiar la sesión y al volver al frente. Cada vez, las
/// listas guardadas de los eventos donde ya no tengo Entrada se borran (`OfflineRosters.keep(only:)`); si ya no tengo
/// ningún permiso, la app regresa a «sin permisos». Lo que llega con otra sesión no se muestra.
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
    private var loadedEmail: String?
    private var loadedGeneration: Int?
    private let repository: any StaffRepository
    private let account: (any StaffAccountRepository)?
    private let session: any StaffAccountSession
    private let rosters: OfflineRosters
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - account: mi cuenta, para decir con cuál entré; sin ella no se dice el correo.
    ///   - rosters: las listas guardadas: se borran las de eventos donde ya no tengo Entrada.
    public init(
        repository: any StaffRepository,
        account: (any StaffAccountRepository)? = nil,
        session: any StaffAccountSession,
        rosters: OfflineRosters,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.account = account
        self.session = session
        self.rosters = rosters
        self.now = now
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
            return profile.hasAccess(at: now()) ? .ready : .noAccess
        }
    }

    /// Mis permisos, con acceso y de esta sesión. Lo usan Hoy, Eventos y la pantalla de un evento.
    public var profile: StaffProfile? {
        stage == .ready ? state.value : nil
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

    /// Al abrir, cada vez que cambia la sesión y al volver al frente.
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
            loadedGeneration = generation
            loadedEmail = nil
            requestNotice = nil
            requestProblem = nil
        }
        async let email = accountEmail()
        do {
            let profile = try await repository.me()
            let mail = await email
            // Una respuesta pedida con otra sesión (otra cuenta, o ninguna) se descarta.
            guard session.isSignedIn, session.generation == generation else { return }
            loadedState = .loaded(profile)
            if let mail { loadedEmail = mail }
            await rosters.keep(only: profile.checkinEventIds(at: now()))
        } catch {
            _ = await email
            guard session.isSignedIn, session.generation == generation, !isCancellation(error) else { return }
            loadedState.fail(with: error)
        }
    }

    /// El correo de mi cuenta; `nil` si no se pudo saber (no detiene la entrada).
    private func accountEmail() async -> String? {
        guard let account else { return nil }
        return try? await account.me().email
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
        guard canRequestAccess, let profile = state.value else { return }
        let generation = session.generation
        isRequesting = true
        requestProblem = nil
        defer { isRequesting = false }
        do {
            let request = try await repository.requestAccess(eventId: nil, permission: nil)
            guard session.generation == generation else { return }
            let others = profile.accessRequests.filter { $0.id != request.id }
            loadedState = .loaded(StaffProfile(
                personId: profile.personId,
                name: profile.name,
                events: profile.events,
                accessRequests: [request] + others,
                ticketKeys: profile.ticketKeys
            ))
            requestNotice = "Solicitud enviada. Tu líder de equipo la revisa desde el panel; te avisamos cuando esté lista."
        } catch {
            guard session.generation == generation else { return }
            requestProblem = StaffText.failure(AppError(error), doing: "enviar tu solicitud")
        }
    }

    /// «Entrar con otra cuenta» sin permisos, o «Cerrar sesión» mientras carga o si falló.
    public func signOut() async {
        await session.signOut()
        loadedState = .loading
        loadedGeneration = nil
        loadedEmail = nil
    }
}
