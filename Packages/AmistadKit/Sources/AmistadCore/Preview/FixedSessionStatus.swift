import Foundation

/// Una sesión fija, para vistas previas y pruebas. Cambiar `isSignedIn` cuenta como entrar o salir (con la
/// misma cuenta): cambia la generación.
@MainActor
public final class FixedSession: SessionAccount {
    public var isSignedIn: Bool {
        didSet { generation += 1 }
    }
    public private(set) var generation = 0
    /// La cuenta que entra; `switchAccount()` la cambia.
    public var account = "cuenta-1"

    public init(isSignedIn: Bool) {
        self.isSignedIn = isSignedIn
    }

    public var accountKey: String? {
        isSignedIn ? account : nil
    }

    /// Sale y vuelve a entrar: otra cuenta, otra generación.
    public func switchAccount() {
        generation += 1
        account = "cuenta-\(generation + 1)"
    }
}
