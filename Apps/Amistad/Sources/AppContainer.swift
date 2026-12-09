import AccountFeature
import AmistadAPI
import AmistadCore
import AnnouncementsFeature
import EventsFeature
import FamilyFeature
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
        var tickets: any TicketsRepository
        var walletPasses: any WalletPassRepository
        var waitlist: any WaitlistRepository
        var messages: any MessagesRepository
        var groups: any GroupsRepository
        var family: any FamilyRepository
        var account: any AccountRepository
        var serviceStatus: any ServiceStatusRepository
    }

    let session: any AccountSession
    let notifications: any PushNotifications
    /// El sitio público: lo que se comparte al invitar y contra lo que se leen los enlaces.
    let siteURL: URL
    /// Inicio vive lo que vive la app.
    let home: HomeViewModel
    /// «Completar perfil» y los avisos de la sesión, encima de toda la app.
    let profile: CompleteProfileViewModel
    /// Mantenimiento y versión, encima de toda la app.
    let gate: ServiceGateViewModel
    /// La hoja de pago con tarjeta (Stripe). La raíz la presenta (`stripeCardSheet(_:)`).
    let cardSheet: any CardPaymentSheet
    /// Mis boletos guardados en el teléfono, para abrirlos sin señal. La raíz avisa cada cambio de sesión.
    let offlineTickets: OfflineTickets
    /// Las llaves de idempotencia de la familia, una para todas sus pantallas y separadas por cuenta (`FamilyMutations`):
    /// la de «Agregar» solo la gasta su respuesta con datos; las demás, su respuesta o el intento de otra acción sobre
    /// la misma persona.
    let familyMutations: FamilyMutations
    /// «Seguir viendo»: lo visto en este teléfono. La raíz avisa cada cambio de sesión (al terminar una, se borra).
    let watchHistory: WatchHistory
    /// «Seguir viendo» de Inicio y de la pestaña Mensajes: uno para los dos.
    let continueWatching: ContinueWatchingViewModel

    private let repositories: Repositories
    /// La configuración remota; sus funciones encendidas se recuerdan entre arranques.
    private let remoteConfig: RemoteConfigStore
    /// Sube cada vez que me registro o cancelo un registro: Inicio, «Mis eventos», el detalle de un registro
    /// y la barra de registro de un evento vuelven a cargar mis registros.
    private let registrationChanges: RegistrationLog
    /// Sube cada vez que cambia mi familia desde la app (agregar, editar, quitar, invitar, unirme, salir): «Mi familia»
    /// y la barra de registro de un evento vuelven a cargarla. Unirme o salir avisan además a `registrationChanges`.
    private let familyChanges: FamilyLog
    /// El cobro con tarjeta, uno para toda la app: sabe qué pagos terminó la hoja y la API todavía confirma.
    private let cardCheckout: CardCheckout
    private let nonces: any AppleNonceProviding
    private let version: String
    private let allowsDevToken: Bool
    /// El aviso de privacidad y los términos de la app (llaves de compilación), mientras el servidor no mande los suyos.
    private let appLegal: LegalLinks

    init(
        session: any AccountSession,
        cardSheet: any CardPaymentSheet,
        ticketStore: any TicketStore,
        watchStore: any WatchProgressStore,
        featuresMemory: any FeaturesMemory,
        updateReminders: any UpdateReminders,
        storeURL: URL?,
        nonces: any AppleNonceProviding,
        notifications: any PushNotifications,
        repositories: Repositories,
        siteURL: URL,
        version: String,
        allowsDevToken: Bool,
        legal: LegalLinks
    ) {
        let remoteConfig = RemoteConfigStore(memory: featuresMemory)
        let registrationChanges = RegistrationLog()
        self.session = session
        familyChanges = FamilyLog()
        self.nonces = nonces
        self.notifications = notifications
        self.repositories = repositories
        self.remoteConfig = remoteConfig
        self.registrationChanges = registrationChanges
        self.cardSheet = cardSheet
        let offlineTickets = OfflineTickets(store: ticketStore, session: session)
        self.offlineTickets = offlineTickets
        familyMutations = FamilyMutations(account: { [session] in session.accountKey })
        let watchHistory = WatchHistory(store: watchStore, session: session)
        self.watchHistory = watchHistory
        continueWatching = ContinueWatchingViewModel(repository: repositories.messages, history: watchHistory)
        cardCheckout = CardCheckout(
            registrations: repositories.myRegistrations,
            sheet: cardSheet,
            session: session,
            submitted: SubmittedCardPayments()
        )
        self.siteURL = siteURL
        self.version = version
        self.allowsDevToken = allowsDevToken
        appLegal = legal
        profile = CompleteProfileViewModel(repository: repositories.account, session: session)
        let serviceStatus = repositories.serviceStatus
        // Al destaparse, Inicio vuelve a cargar (lo decide `HomeViewModel.serviceReopened`).
        let reopened = Relay()
        let gate = ServiceGateViewModel(
            check: { try await serviceStatus.serviceStatus() },
            reminders: updateReminders,
            reopened: { reopened.run() },
            fallbackStoreURL: storeURL,
            appName: "Amistad",
            // En la puerta, sin servidor: los boletos guardados de la cuenta con sesión se ofrecen desde la compuerta,
            // encima de ella.
            savedTickets: { await offlineTickets.saved()?.tickets.isEmpty == false }
        )
        self.gate = gate
        home = HomeViewModel(
            repository: repositories.home,
            session: session,
            registrationChanges: registrationChanges,
            inviteURL: siteURL,
            // La compuerta no la toma de aquí: la suya (`ServiceStatus`) trae el orden de su petición.
            onConfig: { config in remoteConfig.received(config) },
            // Sin red en la puerta: desde el error de Inicio se llega a los boletos guardados.
            hasSavedTickets: { await offlineTickets.saved()?.tickets.isEmpty == false }
        )
        reopened.action = { [home] in Task { await home.serviceReopened() } }
    }

    /// La app de verdad: la API, Supabase Auth y Firebase.
    convenience init(live services: LiveServices) {
        let api = services.api
        self.init(
            session: services.session,
            cardSheet: StripeCardSheet(),
            ticketStore: RegistrationFeature.ticketStore(directory: ProtectedFiles.supportDirectory("Tickets")),
            watchStore: MessagesFeature.watchProgressStore(),
            featuresMemory: HomeFeature.featuresMemory(),
            updateReminders: AccountFeature.updateReminders(),
            storeURL: AppInfo.storeURL,
            nonces: services.nonces,
            notifications: services.push,
            repositories: Repositories(
                home: HomeFeature.liveRepository(api: api),
                announcements: AnnouncementsFeature.liveRepository(api: api),
                preferences: AnnouncementsFeature.livePreferencesRepository(api: api),
                events: EventsFeature.liveRepository(api: api),
                registration: RegistrationFeature.liveRepository(api: api),
                myRegistrations: RegistrationFeature.liveMyRegistrationsRepository(api: api),
                tickets: RegistrationFeature.liveTicketsRepository(api: api),
                walletPasses: RegistrationFeature.liveWalletPassRepository(api: api),
                waitlist: RegistrationFeature.liveWaitlistRepository(api: api),
                messages: MessagesFeature.liveRepository(api: api),
                groups: GroupsFeature.liveRepository(api: api),
                family: FamilyFeature.liveRepository(api: api),
                account: AccountFeature.liveRepository(api: api),
                serviceStatus: AccountFeature.liveServiceStatus(api: api)
            ),
            siteURL: AppInfo.siteURL,
            version: AppInfo.version,
            allowsDevToken: AppInfo.allowsDevToken,
            legal: AppInfo.legal
        )
        services.gates.gate = gate
        // Lo guardado sin sesión era de una sesión que ya terminó (salvo antes del primer desbloqueo).
        let offlineTickets = offlineTickets
        let protectedData = services.isProtectedDataAvailable
        Task { await offlineTickets.launched(protectedDataAvailable: protectedData) }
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
    /// configuración remota no se ofrece registrarse; mientras no llega, vale la última recordada (sin ninguna, sí).
    func makeRegistrationBar(_ event: Event) -> RegistrationBarViewModel {
        RegistrationBarViewModel(
            event: event,
            registrations: repositories.myRegistrations,
            family: repositories.registration,
            session: session,
            changes: registrationChanges,
            familyChanges: familyChanges,
            waitlist: repositories.waitlist,
            isEnabled: { [remoteConfig] in remoteConfig.isRegistrationEnabled },
            cardAvailable: cardCheckout.isAvailable
        )
    }

    /// Registrarse a un evento. Lo que se paga con tarjeta va por `cardCheckout`; sin llave publicable, la tarjeta
    /// se ve sin poder elegirse. Con `offer`, para aceptar un lugar ofrecido de la lista de espera.
    /// - Parameter waitlisted: dónde ya estoy en la lista de espera (lo sabe la barra): ahí no se ofrece anotarse.
    func makeRegistrationFlow(_ event: Event, offer: WaitlistOffer? = nil, waitlisted: Set<String?>? = []) -> RegistrationFlowViewModel {
        RegistrationFlowViewModel(
            event: event,
            repository: repositories.registration,
            registrations: repositories.myRegistrations,
            session: session,
            changes: registrationChanges,
            checkout: cardCheckout,
            offer: offer,
            waitlisted: waitlisted,
            waitlist: repositories.waitlist
        )
    }

    func makeMyEvents() -> MyEventsViewModel {
        MyEventsViewModel(
            repository: repositories.myRegistrations,
            waitlist: repositories.waitlist,
            session: session,
            changes: registrationChanges,
            isWaitlistEnabled: { [remoteConfig] in remoteConfig.isRegistrationEnabled }
        )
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

    /// Mis boletos, o los de un registro.
    func makeTickets(_ scope: TicketsViewModel.Scope) -> TicketsViewModel {
        TicketsViewModel(
            scope: scope,
            repository: repositories.tickets,
            offline: offlineTickets,
            session: session,
            changes: registrationChanges
        )
    }

    /// Un boleto a pantalla completa. Apple Wallet solo con `features.wallet` encendido en la configuración remota. Su
    /// registro dice si la iglesia ya canceló la función (el boleto no lo dice).
    func makeTicket(_ ticket: Ticket) -> TicketViewModel {
        TicketViewModel(
            ticket: ticket,
            repository: repositories.tickets,
            passes: repositories.walletPasses,
            offline: offlineTickets,
            session: session,
            isWalletEnabled: { [remoteConfig] in remoteConfig.isWalletEnabled },
            registrations: repositories.myRegistrations
        )
    }

    /// Un boleto compartido, abierto desde su enlace.
    func makeSharedTicket(token: String) -> SharedTicketViewModel {
        SharedTicketViewModel(
            token: token,
            repository: repositories.tickets,
            offline: offlineTickets,
            session: session,
            changes: registrationChanges
        )
    }

    /// Lo que, al cambiar, pide volver a guardar mis boletos para abrirlos sin señal: la sesión y mis registros.
    /// La raíz lo vigila, junto con volver al frente.
    var ticketsKey: [Int] {
        [session.generation, registrationChanges.version]
    }

    /// Pide mis boletos y los guarda en el teléfono, en segundo plano (`OfflineTickets.refresh`): así abren sin
    /// señal aunque no se haya abierto «Mis boletos».
    func keepTicketsCurrent() async {
        await offlineTickets.refresh(from: repositories.tickets, now: { Date() })
    }

    func makeMessages() -> MessagesViewModel {
        MessagesViewModel(repository: repositories.messages)
    }

    func makeMessage(_ message: MessageSummary, seriesId: Series.ID?) -> MessageViewModel {
        MessageViewModel(messageId: message.id, summary: message, seriesId: seriesId, repository: repositories.messages, history: watchHistory)
    }

    /// La reunión en vivo: el reproductor, sin avance (con el mismo historial, que en vivo nunca se escribe).
    func makeLive(videoId: String, title: String) -> MessageViewModel {
        MessageViewModel(liveVideoId: videoId, title: title, history: watchHistory)
    }

    func makeSeries(id: Series.ID) -> SeriesViewModel {
        SeriesViewModel(id: id, repository: repositories.messages, history: watchHistory)
    }

    func makeSeriesList() -> SeriesListViewModel {
        SeriesListViewModel(repository: repositories.messages)
    }

    /// Grupos encendidos en la configuración remota (`features.groups`): apagados, la pestaña no aparece. Mientras no
    /// llega, vale la última recordada (sin ninguna, sí, como el registro).
    var isGroupsEnabled: Bool {
        remoteConfig.isGroupsEnabled
    }

    func makeGroups() -> GroupsViewModel {
        GroupsViewModel(repository: repositories.groups)
    }

    /// Un grupo, con «Quiero unirme»: pide cuenta; mi perfil para la confirmación sale de Cuenta (`me`). Con
    /// `features.groups` apagado no se ofrece unirse.
    func makeGroupDetail(_ group: GroupSummary) -> GroupDetailViewModel {
        GroupDetailViewModel(
            group: group,
            repository: repositories.groups,
            profiles: AccountJoinProfile(account: repositories.account),
            session: session,
            isEnabled: { [remoteConfig] in remoteConfig.isGroupsEnabled }
        )
    }

    /// «Mi familia». Invitar a otro adulto solo con `features.familySharing` encendido en la configuración remota
    /// (sin configuración ni recuerdo, apagado). Mis registros próximos, de Registro, dicen qué eventos impiden quitar
    /// a alguien.
    func makeFamily() -> FamilyViewModel {
        FamilyViewModel(
            repository: repositories.family,
            session: session,
            changes: familyChanges,
            registrationChanges: registrationChanges,
            upcoming: UpcomingRegistrations(registrations: repositories.myRegistrations),
            isSharingEnabled: { [remoteConfig] in remoteConfig.isFamilySharingEnabled },
            // Salí: los boletos guardados de los registros que se quedaron en la familia ya no son míos.
            leftFamily: { [offlineTickets] personId, generation in
                await offlineTickets.leftFamily(personId: personId, generation: generation)
            },
            mutations: familyMutations
        )
    }

    /// Agregar a alguien a mi familia desde «Agregar a otra persona» del registro.
    func makeAddFamilyMember(saved: @escaping @MainActor (Family.Member) -> Void) -> MemberFormViewModel {
        MemberFormViewModel(
            repository: repositories.family, session: session, changes: familyChanges, saved: saved, mutations: familyMutations
        )
    }

    /// «¿Eres tú?»: una invitación a una familia, abierta desde su enlace. Si la función está apagada, lo dice la API.
    func makeFamilyInvitation(token: String) -> InvitationViewModel {
        InvitationViewModel(
            token: token,
            repository: repositories.family,
            session: session,
            changes: familyChanges,
            registrationChanges: registrationChanges,
            mutations: familyMutations
        )
    }

    /// Se abrió una notificación de familia («se unió», «salió»): mi familia, y con ella mis registros y boletos,
    /// cambiaron fuera de la app.
    func familyChangedElsewhere() {
        familyChanges.record()
        registrationChanges.record()
    }

    func makeAnnouncements() -> AnnouncementsViewModel {
        AnnouncementsViewModel(repository: repositories.announcements, session: session)
    }

    func makeAnnouncementDetail(id: Announcement.ID, announcement: Announcement?) -> AnnouncementDetailViewModel {
        AnnouncementDetailViewModel(
            id: id,
            announcement: announcement,
            repository: repositories.announcements,
            session: session,
            site: siteURL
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
            legal: { [remoteConfig, gate, appLegal] in
                LegalLinks.resolve(server: remoteConfig.value?.texts ?? gate.texts, app: appLegal)
            }
        )
    }

    func makeSignIn() -> SignInViewModel {
        SignInViewModel(session: session, nonces: nonces, allowsDevToken: allowsDevToken, legal: { [remoteConfig, gate, appLegal] in
            LegalLinks.resolve(server: remoteConfig.value?.texts ?? gate.texts, app: appLegal)
        })
    }

    func makeAccount() -> AccountViewModel {
        AccountViewModel(repository: repositories.account, session: session)
    }
}

/// Mis registros próximos para «Mi familia», de Registro: Familia no lo conoce.
private struct UpcomingRegistrations: UpcomingRegistrationsRepository {
    let registrations: any MyRegistrationsRepository

    func upcomingRegistrations() async throws -> [MyRegistration] {
        try await registrations.registrations(.upcoming)
    }
}

/// Mi perfil para «Quiero unirme», de Cuenta: Grupos no la conoce.
private struct AccountJoinProfile: JoinProfileRepository {
    let account: any AccountRepository

    func me() async throws -> Me {
        try await account.me()
    }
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

/// Los cambios a mi familia hechos desde la app: una sola, armada aquí y pasada por inicializador a quien la cambia y a
/// quien la muestra (ver `FamilyChanges`). Es `@Observable`, como `RegistrationLog`.
@MainActor
@Observable
final class FamilyLog: FamilyChanges {
    private(set) var version = 0

    func record() {
        version += 1
    }
}
