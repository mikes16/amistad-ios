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
import RegistrationFeature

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
        var registration: any RegistrationRepository
        var myRegistrations: any MyRegistrationsRepository
        var messages: any MessagesRepository
        var groups: any GroupsRepository
        var account: any AccountRepository
    }

    let session: any AccountSession
    let notifications: any PushNotifications
    /// El sitio público: lo que se comparte al invitar y contra lo que se leen los enlaces.
    let siteURL: URL
    /// Inicio vive lo que vive la app.
    let home: HomeViewModel
    /// «Completar perfil» y los avisos de la sesión, encima de toda la app.
    let profile: CompleteProfileViewModel
    /// La hoja de pago con tarjeta (Stripe). La raíz la presenta (`stripeCardSheet(_:)`).
    let cardSheet: any CardPaymentSheet

    private let repositories: Repositories
    private let remoteConfig: RemoteConfigStore
    /// Sube cada vez que me registro o cancelo un registro: Inicio, «Mis eventos», el detalle de un registro
    /// y la barra de registro de un evento vuelven a cargar mis registros.
    private let registrationChanges: RegistrationLog
    /// El cobro con tarjeta, uno para toda la app: sabe qué pagos terminó la hoja y la API todavía confirma.
    private let cardCheckout: CardCheckout
    private let nonces: any AppleNonceProviding
    private let version: String
    private let allowsDevToken: Bool

    init(
        session: any AccountSession,
        cardSheet: any CardPaymentSheet,
        nonces: any AppleNonceProviding,
        notifications: any PushNotifications,
        repositories: Repositories,
        siteURL: URL,
        version: String,
        allowsDevToken: Bool
    ) {
        let remoteConfig = RemoteConfigStore()
        let registrationChanges = RegistrationLog()
        self.session = session
        self.nonces = nonces
        self.notifications = notifications
        self.repositories = repositories
        self.remoteConfig = remoteConfig
        self.registrationChanges = registrationChanges
        self.cardSheet = cardSheet
        cardCheckout = CardCheckout(
            registrations: repositories.myRegistrations,
            sheet: cardSheet,
            session: session,
            submitted: SubmittedCardPayments()
        )
        self.siteURL = siteURL
        self.version = version
        self.allowsDevToken = allowsDevToken
        profile = CompleteProfileViewModel(repository: repositories.account, session: session)
        home = HomeViewModel(
            repository: repositories.home,
            session: session,
            registrationChanges: registrationChanges,
            inviteURL: siteURL,
            onConfig: { remoteConfig.value = $0 }
        )
    }

    /// La app de verdad: la API, Supabase Auth y Firebase.
    convenience init(live services: LiveServices) {
        let api = services.api
        self.init(
            session: services.session,
            cardSheet: StripeCardSheet(),
            nonces: services.nonces,
            notifications: services.push,
            repositories: Repositories(
                home: HomeFeature.liveRepository(api: api),
                announcements: AnnouncementsFeature.liveRepository(api: api),
                preferences: AnnouncementsFeature.livePreferencesRepository(api: api),
                events: EventsFeature.liveRepository(api: api),
                registration: RegistrationFeature.liveRepository(api: api),
                myRegistrations: RegistrationFeature.liveMyRegistrationsRepository(api: api),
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
        let registrations = FakeRegistrationRepository()
        return AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            cardSheet: PreviewCardSheet(),
            nonces: FixedAppleNonces(),
            notifications: PreviewNotifications(),
            repositories: Repositories(
                home: FakeHomeRepository(),
                announcements: FakeAnnouncementsRepository(),
                preferences: FakeNotificationPreferencesRepository(),
                events: FakeEventsRepository(),
                registration: registrations,
                myRegistrations: registrations,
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
        EventDetailViewModel(event: event, repository: repositories.events)
    }

    /// Un evento del que solo se sabe el id: llega de una notificación o de un enlace.
    func makeEventDetail(id: EventCard.ID) -> EventDetailViewModel {
        EventDetailViewModel(id: id, repository: repositories.events)
    }

    /// La barra de registro al pie del detalle de un evento. Con `features.registration` apagado en la
    /// configuración remota no se ofrece registrarse; mientras no llega la configuración, sí.
    func makeRegistrationBar(_ event: Event) -> RegistrationBarViewModel {
        RegistrationBarViewModel(
            event: event,
            registrations: repositories.myRegistrations,
            family: repositories.registration,
            session: session,
            changes: registrationChanges,
            isEnabled: { [remoteConfig] in remoteConfig.value?.features.registration ?? true },
            cardAvailable: cardCheckout.isAvailable
        )
    }

    /// Registrarse a un evento. Lo que se paga con tarjeta va por `cardCheckout`; sin llave publicable, la tarjeta
    /// se ve sin poder elegirse.
    func makeRegistrationFlow(_ event: Event) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: event,
            repository: repositories.registration,
            registrations: repositories.myRegistrations,
            session: session,
            changes: registrationChanges,
            checkout: cardCheckout
        )
    }

    func makeMyEvents() -> MyEventsViewModel {
        MyEventsViewModel(repository: repositories.myRegistrations, session: session, changes: registrationChanges)
    }

    func makeRegistrationDetail(id: MyRegistration.ID, registration: MyRegistration?) -> RegistrationDetailViewModel {
        RegistrationDetailViewModel(
            id: id,
            registration: registration,
            repository: repositories.myRegistrations,
            session: session,
            changes: registrationChanges,
            checkout: cardCheckout
        )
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

/// Los cambios a mis registros hechos desde la app: una sola, armada aquí y pasada por inicializador a quien
/// registra o cancela y a quien muestra mis registros (ver `RegistrationChanges`). Es `@Observable`: las
/// vistas que leen `version` (por el `reloadKey` de su view model) vuelven a cargar cuando sube.
@MainActor
@Observable
final class RegistrationLog: RegistrationChanges {
    private(set) var version = 0

    func record() {
        version += 1
    }
}
