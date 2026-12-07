import AccountFeature
import AmistadAPI
import AmistadCore
import Foundation
import Observation

/// Arma Servidores: la sesión, las notificaciones y el repositorio de la cuenta, y fabrica los view models.
///
/// Es el único lugar que conoce las implementaciones. Viaja a las vistas por `.environment`.
@MainActor
@Observable
final class AppContainer {
    let session: any AccountSession
    let notifications: any NotificationPermissions

    private let account: any AccountRepository
    private let allowsDevToken: Bool

    init(
        session: any AccountSession,
        notifications: any NotificationPermissions,
        account: any AccountRepository,
        allowsDevToken: Bool
    ) {
        self.session = session
        self.notifications = notifications
        self.account = account
        self.allowsDevToken = allowsDevToken
    }

    /// La app de verdad: la API, el llavero y Firebase.
    convenience init(live services: LiveServices) {
        self.init(
            session: services.session,
            notifications: services.push,
            account: AccountFeature.liveRepository(api: services.api),
            allowsDevToken: AppInfo.allowsDevToken
        )
    }

    /// Sin red: el repositorio falso de Cuenta, con sesión. Para vistas previas.
    static var preview: AppContainer {
        AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            notifications: PreviewNotifications(.notDetermined),
            account: FakeAccountRepository(),
            allowsDevToken: true
        )
    }

    // MARK: - View models

    func makeStaffWelcome() -> StaffWelcomeViewModel {
        StaffWelcomeViewModel(repository: account, session: session, permissions: notifications)
    }

    func makeSignIn() -> SignInViewModel {
        SignInViewModel(session: session, allowsDevToken: allowsDevToken)
    }
}
