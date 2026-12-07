import Foundation

/// Una sesión fija, para vistas previas y pruebas. Cambiar `isSignedIn` cuenta como entrar o salir: cambia
/// la generación.
@MainActor
public final class FixedSession: SessionStatus {
    public var isSignedIn: Bool {
        didSet { generation += 1 }
    }
    public private(set) var generation = 0

    public init(isSignedIn: Bool) {
        self.isSignedIn = isSignedIn
    }

    /// Sale y vuelve a entrar: otra cuenta, otra generación.
    public func switchAccount() {
        generation += 1
    }
}
