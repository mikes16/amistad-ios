import AccountFeature
import AmistadAPI
import AmistadCore
import AnnouncementsFeature
import EventsFeature
import Foundation
import GroupsFeature
import HomeFeature
import MessagesFeature
import Observation

/// Arma Amistad: la sesión, las notificaciones y los repositorios, y fabrica los view models.
///
/// Es el único lugar que conoce las implementaciones. Cada pantalla recibe su view model ya armado;
/// cada view model recibe protocolos por su inicializador. Viaja a las vistas por `.environment`.
@MainActor
@Observable
final class AppContainer {
    /// Los repositorios de las funcionalidades: los reales, o los falsos en `preview`.
    struct Repositories {
        var home: any HomeRepository
        var announcements: any AnnouncementsRepository
        var preferences: any NotificationPreferencesRepository
        var events: any EventsRepository
        var messages: any MessagesRepository
        var groups: any GroupsRepository
        var account: any AccountRepository
    }

    let session: any AccountSession
    let notifications: any PushNotifications
    /// El sitio público: lo que se comparte al invitar y contra lo que se leen los enlaces.
    let siteURL: URL
    /// Inicio vive lo que vive la app: «Mis eventos» lee de aquí mis registros.
    let home: HomeViewModel
    /// «Completar perfil» y los avisos de la sesión, encima de toda la app.
    let profile: CompleteProfileViewModel

    private let repositories: Repositories
    private let remoteConfig: RemoteConfigStore
    private let nonces: any AppleNonceProviding
    private let version: String
    private let allowsDevToken: Bool

    init(
        session: any AccountSession,
        nonces: any AppleNonceProviding,
        notifications: any PushNotifications,
        repositories: Repositories,
        siteURL: URL,
        version: String,
        allowsDevToken: Bool
    ) {
        let remoteConfig = RemoteConfigStore()
        self.session = session
        self.nonces = nonces
        self.notifications = notifications
        self.repositories = repositories
        self.remoteConfig = remoteConfig
        self.siteURL = siteURL
        self.version = version
        self.allowsDevToken = allowsDevToken
        profile = CompleteProfileViewModel(repository: repositories.account, session: session)
        home = HomeViewModel(
            repository: repositories.home,
            session: session,
            inviteURL: siteURL,
            onConfig: { remoteConfig.value = $0 }
        )
    }

    /// La app de verdad: la API, Supabase Auth y Firebase.
    convenience init(live services: LiveServices) {
        let api = services.api
        self.init(
            session: services.session,
            nonces: services.nonces,
            notifications: services.push,
            repositories: Repositories(
                home: HomeFeature.liveRepository(api: api),
                announcements: AnnouncementsFeature.liveRepository(api: api),
                preferences: AnnouncementsFeature.livePreferencesRepository(api: api),
                events: EventsFeature.liveRepository(api: api),
                messages: MessagesFeature.liveRepository(api: api),
                groups: GroupsFeature.liveRepository(api: api),
                account: AccountFeature.liveRepository(api: api)
            ),
            siteURL: AppInfo.siteURL,
            version: AppInfo.version,
            allowsDevToken: AppInfo.allowsDevToken
        )
    }

    /// Sin red: los repositorios falsos de cada funcionalidad, con sesión. Para vistas previas.
    static var preview: AppContainer {
        AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            nonces: FixedAppleNonces(),
            notifications: PreviewNotifications(),
            repositories: Repositories(
                home: FakeHomeRepository(),
                announcements: FakeAnnouncementsRepository(),
                preferences: FakeNotificationPreferencesRepository(),
                events: FakeEventsRepository(),
                messages: FakeMessagesRepository(),
                groups: FakeGroupsRepository(),
                account: FakeAccountRepository()
            ),
            siteURL: URL(string: "https://somosamistad.org")!,
            version: "0.1.0",
            allowsDevToken: true
        )
    }

    // MARK: - View models

    func makeEvents() -> EventsViewModel {
        EventsViewModel(repository: repositories.events)
    }

    func makeEventDetail(_ event: EventCard) -> EventDetailViewModel {
        EventDetailViewModel(event: event)
    }

    func makeMyEvents() -> MyEventsViewModel {
        MyEventsViewModel(registrations: { [home] in home.registrations })
    }

    func makeTickets(_ registration: MyRegistration) -> TicketsViewModel {
        TicketsViewModel(registration: registration)
    }

    func makeMessages() -> MessagesViewModel {
        MessagesViewModel(repository: repositories.messages)
    }

    func makeGroups() -> GroupsViewModel {
        GroupsViewModel(repository: repositories.groups)
    }

    func makeAnnouncements() -> AnnouncementsViewModel {
        AnnouncementsViewModel(repository: repositories.announcements, session: session)
    }

    func makeAnnouncementDetail(id: Announcement.ID, announcement: Announcement?) -> AnnouncementDetailViewModel {
        AnnouncementDetailViewModel(
            id: id,
            announcement: announcement,
            repository: repositories.announcements,
            session: session
        )
    }

    func makeNotificationSettings() -> NotificationSettingsViewModel {
        NotificationSettingsViewModel(
            repository: repositories.preferences,
            session: session,
            permissions: notifications
        )
    }

    func makeMore() -> MoreViewModel {
        MoreViewModel(
            repository: repositories.account,
            session: session,
            version: version,
            legalTexts: { [remoteConfig] in remoteConfig.value?.texts }
        )
    }

    func makeSignIn() -> SignInViewModel {
        SignInViewModel(session: session, nonces: nonces, allowsDevToken: allowsDevToken)
    }

    func makeAccount() -> AccountViewModel {
        AccountViewModel(repository: repositories.account, session: session)
    }
}

/// La última configuración remota que llegó con Inicio: funciones encendidas, textos legales y ajustes.
@MainActor
@Observable
final class RemoteConfigStore {
    var value: RemoteConfig?
}
