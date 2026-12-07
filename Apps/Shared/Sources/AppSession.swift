import AccountFeature
import AmistadCore
import Foundation

/// Entrar y salir de la cuenta, como lo pide Cuenta (`AccountSession`).
///
/// Junta la sesión guardada con el registro del teléfono: al entrar lo registra y al salir lo da de baja
/// primero, mientras el token todavía sirve.
@MainActor
final class AppSession: AccountSession {
    private let store: SessionStore
    private let push: PushManager

    init(store: SessionStore, push: PushManager) {
        self.store = store
        self.push = push
    }

    /// `SessionStore` es `@Observable`: una vista que lee esto se vuelve a dibujar cuando cambia.
    var isSignedIn: Bool { store.isSignedIn }

    func signIn(token: String) async {
        store.signIn(token: token)
        await push.syncDevice()
    }

    func signOut() async {
        await push.unregisterDevice()
        store.signOut()
    }
}
