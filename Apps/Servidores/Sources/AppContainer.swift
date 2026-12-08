import AccountFeature
import AmistadAPI
import AmistadCore
import Foundation
import Observation
import StaffFeature

/// Arma Servidores: la sesión, las notificaciones, los repositorios y las listas guardadas, y fabrica los view models.
///
/// Es el único lugar que conoce las implementaciones. Cada pantalla recibe su view model ya armado; cada view model
/// recibe protocolos por su inicializador. Viaja a las vistas por `.environment`.
@MainActor
@Observable
final class AppContainer {
    let session: any AccountSession
    let notifications: any PushNotifications
    /// El sitio público: contra él se leen los enlaces (`/servidores/eventos/<id>`).
    let siteURL: URL
    /// «Completar perfil» y los avisos de la sesión, encima de toda la app.
    let profile: CompleteProfileViewModel
    /// La entrada: sin sesión, sin permisos o con permisos. Vive lo que vive la app; Hoy, Eventos y cada evento leen de
    /// ella mis permisos.
    let entry: StaffEntryViewModel
    /// Las listas de asistentes guardadas en el teléfono. La raíz avisa cada cambio de sesión.
    let rosters: OfflineRosters
    /// Mis permisos guardados en el teléfono, para entrar sin red. La raíz avisa cada cambio de sesión.
    let savedProfile: OfflineProfile

    private let staffSession: StaffSessionAdapter
    private let account: any AccountRepository
    private let staff: any StaffRepository
    private let nonces: any AppleNonceProviding
    private let allowsDevToken: Bool

    init(
        session: any AccountSession,
        nonces: any AppleNonceProviding,
        notifications: any PushNotifications,
        account: any AccountRepository,
        staff: any StaffRepository & RosterRepository,
        rosterStore: any RosterStore,
        profileStore: any StaffProfileStore,
        siteURL: URL,
        allowsDevToken: Bool
    ) {
        let staffSession = StaffSessionAdapter(session: session)
        let rosters = OfflineRosters(store: rosterStore, session: staffSession, repository: staff)
        let savedProfile = OfflineProfile(store: profileStore, session: staffSession)
        self.session = session
        self.staffSession = staffSession
        self.nonces = nonces
        self.notifications = notifications
        self.account = account
        self.staff = staff
        self.siteURL = siteURL
        self.allowsDevToken = allowsDevToken
        self.rosters = rosters
        self.savedProfile = savedProfile
        profile = CompleteProfileViewModel(repository: account, session: session)
        entry = StaffEntryViewModel(
            repository: staff,
            account: StaffAccount(account: account),
            session: staffSession,
            rosters: rosters,
            savedProfile: savedProfile
        )
    }

    /// La app de verdad: la API, Supabase Auth y Firebase.
    convenience init(live services: LiveServices) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.init(
            session: services.session,
            nonces: services.nonces,
            notifications: services.push,
            account: AccountFeature.liveRepository(api: services.api),
            staff: StaffFeature.liveRepository(api: services.api),
            rosterStore: StaffFeature.rosterStore(directory: support.appendingPathComponent("Rosters", isDirectory: true)),
            profileStore: StaffFeature.profileStore(directory: support.appendingPathComponent("Staff", isDirectory: true)),
            siteURL: AppInfo.siteURL,
            allowsDevToken: AppInfo.allowsDevToken
        )
        // Lo guardado sin sesión era de una sesión que ya terminó (salvo antes del primer desbloqueo).
        let rosters = rosters
        let savedProfile = savedProfile
        let protectedData = services.isProtectedDataAvailable
        Task {
            await rosters.launched(protectedDataAvailable: protectedData)
            await savedProfile.launched(protectedDataAvailable: protectedData)
        }
    }

    /// Sin red: los repositorios falsos, con sesión. Para vistas previas.
    static var preview: AppContainer {
        AppContainer(
            session: FakeAccountSession(isSignedIn: true),
            nonces: FixedAppleNonces(),
            notifications: PreviewNotifications(.notDetermined),
            account: FakeAccountRepository(),
            staff: FakeStaffRepository(),
            rosterStore: MemoryRosterStore(),
            profileStore: MemoryProfileStore(),
            siteURL: URL(string: "https://somosamistad.org")!,
            allowsDevToken: true
        )
    }

    // MARK: - View models

    func makeToday() -> TodayViewModel {
        TodayViewModel(
            repository: staff,
            session: staffSession,
            profile: { [entry] in entry.profile },
            source: { [entry] in entry.source },
            refresh: { [entry] in await entry.recheck() },
            permissions: notifications
        )
    }

    /// «Eventos»: de lo que la entrada ya pidió; jalar para refrescar vuelve a pedir mis permisos.
    func makeEvents() -> StaffEventsViewModel {
        StaffEventsViewModel(profile: { [entry] in entry.profile }, refresh: { [entry] in await entry.recheck() })
    }

    func makeEvent(id: String) -> StaffEventViewModel {
        StaffEventViewModel(eventId: id, repository: staff, rosters: rosters, session: staffSession, profile: { [entry] in entry.profile })
    }

    /// La lista de un evento. La huella de mi Entrada y las llaves las lee de mis permisos en cada uso.
    func makeRoster(eventId: String) -> RosterViewModel {
        RosterViewModel(
            eventId: eventId,
            title: entry.profile?.event(eventId)?.title.localized ?? "Lista",
            repository: staff,
            rosters: rosters,
            session: staffSession,
            profile: { [entry] in entry.profile }
        )
    }

    func makeRosterEntry(_ registration: RosterRegistration, sessions: [StaffSession]) -> RosterEntryViewModel {
        RosterEntryViewModel(registration: registration, sessions: sessions)
    }

    func makeSignIn() -> SignInViewModel {
        SignInViewModel(session: session, nonces: nonces, allowsDevToken: allowsDevToken)
    }

    func makeAccount() -> AccountViewModel {
        AccountViewModel(repository: account, session: session)
    }
}

/// La sesión de Cuenta, como la usa Servidores: saber cuál es y salir.
@MainActor
private final class StaffSessionAdapter: StaffAccountSession {
    let session: any AccountSession

    init(session: any AccountSession) {
        self.session = session
    }

    var isSignedIn: Bool { session.isSignedIn }
    var generation: Int { session.generation }
    var accountKey: String? { session.accountKey }
    var isSigningOut: Bool { session.isSigningOut }

    func signOut() async {
        await session.signOut()
    }
}

/// Mi cuenta para la entrada de Servidores, de Cuenta: Servidores no la conoce.
private struct StaffAccount: StaffAccountRepository {
    let account: any AccountRepository

    func me() async throws -> Me {
        try await account.me()
    }
}
