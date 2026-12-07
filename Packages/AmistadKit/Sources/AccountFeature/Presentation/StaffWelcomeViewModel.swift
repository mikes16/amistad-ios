import AmistadCore
import Foundation
import Observation

/// La entrada de Servidores: sin sesión pide entrar; con sesión y sin acceso de servidor lo explica; con
/// acceso muestra la pantalla de inicio (y el permiso de notificaciones).
///
/// Las pantallas de la entrada (Hoy, escanear, taquilla) llegan con `StaffFeature` en el paso 7.
@MainActor
@Observable
public final class StaffWelcomeViewModel {
    /// Qué se ve.
    public enum Stage: Equatable, Sendable {
        case signedOut
        case loading
        /// Con sesión, pero sin ningún permiso vigente de servidor.
        case noAccess(Me)
        case ready(Me)
        case failed(AppError)
    }

    /// Mi cuenta, con sesión. Si es de otra sesión, cuenta como cargando.
    public var state: ViewState<Me> {
        guard session.isSignedIn, loadedGeneration == session.generation else { return .loading }
        return loadedState
    }
    /// «Revisar de nuevo» está trabajando.
    public private(set) var isRechecking = false

    private var loadedState: ViewState<Me> = .loading
    /// De qué sesión es `loadedState`.
    private var loadedGeneration: Int?
    private let repository: any AccountRepository
    private let session: any AccountSession
    private let permissions: any NotificationPermissions
    private let now: @Sendable () -> Date

    public init(
        repository: any AccountRepository,
        session: any AccountSession,
        permissions: any NotificationPermissions,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.session = session
        self.permissions = permissions
        self.now = now
    }

    public var isSignedIn: Bool { session.isSignedIn }

    /// Cambia con cada entrada y cada salida: la pantalla vuelve a cargar.
    public var sessionGeneration: Int { session.generation }

    public var stage: Stage {
        guard session.isSignedIn else { return .signedOut }
        switch state {
        case .loading, .empty:
            return .loading
        case .failed(let error):
            return .failed(error)
        case .loaded(let me):
            return me.hasStaffAccess ? .ready(me) : .noAccess(me)
        }
    }

    /// «Sábado 12 de diciembre».
    public var today: String { Fmt.longDay(now()) }

    /// «Hola» o «Hola, Ana».
    public var greeting: String {
        guard let name = state.value?.firstName, !name.isEmpty else { return "Hola" }
        return "Hola, \(name)"
    }

    /// El botón «Activar notificaciones» se ofrece mientras no se ha preguntado.
    public var offersNotifications: Bool {
        permissions.permission == .notDetermined
    }

    /// Se llama al abrir la pantalla, cada vez que cambia la sesión y al volver al frente.
    public func load() async {
        guard session.isSignedIn else {
            loadedState = .loading
            loadedGeneration = nil
            return
        }
        let generation = session.generation
        if loadedGeneration != generation {
            loadedState = .loading
            loadedGeneration = generation
        }
        do {
            let me = try await repository.me()
            // Una respuesta pedida con otra sesión (otra cuenta, o ninguna) se descarta.
            guard session.isSignedIn, session.generation == generation else { return }
            loadedState = .loaded(me)
        } catch {
            guard session.isSignedIn, session.generation == generation else { return }
            loadedState.fail(with: error)
        }
    }

    /// «Revisar de nuevo», sin acceso: a lo mejor ya me lo dieron.
    public func recheck() async {
        guard !isRechecking else { return }
        isRechecking = true
        defer { isRechecking = false }
        await load()
    }

    public func requestNotifications() async {
        await permissions.requestPermission()
    }

    /// Se está cerrando la sesión: los botones muestran que trabaja.
    public var isSigningOut: Bool { session.isSigningOut }

    /// «Entrar con otra cuenta» sin acceso, o «Cerrar sesión» mientras carga o si falló.
    public func signOut() async {
        await session.signOut()
        loadedState = .loading
        loadedGeneration = nil
    }
}
