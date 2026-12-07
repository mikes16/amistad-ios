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
    /// «Completar perfil» y los avisos de la sesión, encima de toda la app.
    let profile: CompleteProfileViewModel

    private let account: any AccountRepository
    private let nonces: any AppleNonceProviding
    private let allowsDevToken: Bool

    init(
        session: any AccountSession,
        nonces: any AppleNonceProviding,
        notifications: any NotificationPermissions,
        account: any AccountRepository,
        allowsDevToken: Bool
    ) {
        self.session = session
        self.nonces = nonces
        self.notifications = notifications
        self.account = account
        self.allowsDevToken = allowsDevToken
        profile = CompleteProfileViewModel(repository: account, session: session)
    }

    /// La app de verdad: la API, Supabase Auth y Firebase.
    convenience init(live services: LiveServices) {
        self.init(
            session: services.session,
            nonces: services.nonces,
            notifications: services.push,
            account: AccountFeature.liveRepository(api: services.api),
            allowsDevToken: AppInfo.allowsDevToken
        )
    }

    /// Sin red: el repositorio falso de Cuenta, con sesión. Para vistas previas.
    static var preview: AppContainer {
        AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            nonces: FixedAppleNonces(),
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
        SignInViewModel(session: session, nonces: nonces, allowsDevToken: allowsDevToken)
    }

    func makeAccount() -> AccountViewModel {
        AccountViewModel(repository: account, session: session)
    }
}
