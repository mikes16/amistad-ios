import Foundation

/// Una sesión fija, para vistas previas y pruebas.
@MainActor
public final class FixedSession: SessionStatus {
    public var isSignedIn: Bool

    public init(isSignedIn: Bool) {
        self.isSignedIn = isSignedIn
    }
}
