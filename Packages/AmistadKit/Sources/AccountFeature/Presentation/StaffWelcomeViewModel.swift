import AmistadCore
import Foundation
import Observation

/// La entrada de Servidores: sesión, el estado del acceso y el permiso de notificaciones.
///
/// Las pantallas de la entrada (Hoy, escanear, taquilla) llegan con `StaffFeature` en el paso 7.
@MainActor
@Observable
public final class StaffWelcomeViewModel {
    /// Mi cuenta, con sesión.
    public private(set) var state: ViewState<Me> = .loading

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

    /// «Sábado 12 de diciembre».
    public var today: String { Fmt.longDay(now()) }

    /// «Hola» o «Hola, Ana».
    public var greeting: String {
        guard let name = state.value?.firstName, !name.isEmpty else { return "Hola" }
        return "Hola, \(name)"
    }

    /// Si mi acceso de servidor está activo.
    public var access: AccessStatus? {
        state.value.map { $0.hasStaffAccess ? .active : .missing }
    }

    /// El botón «Activar notificaciones» se ofrece mientras no se ha preguntado.
    public var offersNotifications: Bool {
        permissions.permission == .notDetermined
    }

    /// Se llama al abrir la pantalla y cada vez que cambia la sesión.
    public func load() async {
        guard session.isSignedIn else {
            state = .loading
            return
        }
        do {
            state = .loaded(try await repository.me())
        } catch {
            state.fail(with: error)
        }
    }

    public func requestNotifications() async {
        await permissions.requestPermission()
    }

    public func signOut() async {
        await session.signOut()
    }
}

/// El acceso de servidor, como se le explica a la persona.
public enum AccessStatus: Equatable, Sendable {
    case active
    case missing

    public var message: String {
        switch self {
        case .active: return "Tu acceso está activo. Aquí vas a ver los eventos de hoy."
        case .missing: return "Todavía no tienes acceso a ningún evento. Pídelo a tu coordinador."
        }
    }
}
