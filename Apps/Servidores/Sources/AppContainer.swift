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
    /// Mantenimiento y versión: encima de la app, salvo del escáner con el turno abierto y de la cola de entradas.
    let gate: ServiceGateViewModel
    /// La entrada: sin sesión, sin permisos o con permisos. Vive lo que vive la app; Hoy, Eventos y cada evento leen de
    /// ella mis permisos.
    let entry: StaffEntryViewModel
    /// Las listas de asistentes guardadas en el teléfono. La raíz avisa cada cambio de sesión.
    let rosters: OfflineRosters
    /// Mis permisos guardados en el teléfono, para entrar sin red. La raíz avisa cada cambio de sesión.
    let savedProfile: OfflineProfile
    /// Las entradas marcadas en este teléfono y su subida. No sigue las reglas de borrado de la lista: lo pendiente
    /// se queda para su cuenta. La raíz avisa cada cambio de sesión y la sube al volver la red, al volver al frente y
    /// cada cierto tiempo.
    let scans: ScanQueue
    /// Los cobros en puerta (ventas y pagos) que salieron sin respuesta, por cuenta y evento: mientras haya uno en un
    /// evento, ahí no se cobra otra cosa, desde ninguna pantalla y tampoco después de reiniciar. No se borran al salir.
    let charges: PendingCharges
    /// Lo que otra cuenta dejó pendiente en este teléfono: pasados 30 días sin que entre, se descarta a mano. La raíz lo
    /// pone al día al arrancar, al cambiar la sesión, al volver al frente y al irse al fondo.
    let others: OthersPendingViewModel
    /// Si hay red: la raíz lo pone al día (`NetworkWatch`); el escáner lo lee al marcar cada entrada.
    let connectivity = Connectivity()
    /// Qué tan atrasado o adelantado va el reloj del teléfono (`staffMe` y cada lote traen la hora del servidor).
    let serverClock: ServerClock

    private let staffSession: StaffSessionAdapter
    private let account: any AccountRepository
    private let staff: any StaffAPI
    private let crypto: any TicketCrypto
    private let nonces: any AppleNonceProviding
    private let allowsDevToken: Bool
    /// El aviso de privacidad y los términos de la app (llaves de compilación), mientras el servidor no mande los suyos.
    private let appLegal: LegalLinks

    init(
        session: any AccountSession,
        nonces: any AppleNonceProviding,
        notifications: any PushNotifications,
        account: any AccountRepository,
        serviceStatus: any ServiceStatusRepository,
        updateReminders: any UpdateReminders,
        storeURL: URL?,
        staff: any StaffAPI,
        rosterStore: any RosterStore,
        profileStore: any StaffProfileStore,
        scanStore: any ScanStore,
        chargeStore: any PendingChargeStore,
        presenceStore: any AccountPresenceStore,
        crypto: any TicketCrypto,
        deviceId: String?,
        siteURL: URL,
        allowsDevToken: Bool,
        legal: LegalLinks
    ) {
        let staffSession = StaffSessionAdapter(session: session)
        let rosters = OfflineRosters(store: rosterStore, session: staffSession, repository: staff)
        let savedProfile = OfflineProfile(store: profileStore, session: staffSession)
        let scans = ScanQueue(store: scanStore, session: staffSession, repository: staff, rosters: rosters, deviceId: deviceId)
        self.session = session
        self.staffSession = staffSession
        self.nonces = nonces
        self.notifications = notifications
        self.account = account
        self.staff = staff
        self.siteURL = siteURL
        self.allowsDevToken = allowsDevToken
        appLegal = legal
        self.rosters = rosters
        self.savedProfile = savedProfile
        self.scans = scans
        self.crypto = crypto
        profile = CompleteProfileViewModel(repository: account, session: session)
        // Al terminar el mantenimiento (o aceptarse la versión), lo marcado en la puerta se sube sin esperar y la entrada
        // vuelve a pedir mis permisos si lo que se ve es lo guardado (lo decide `serviceReopened`).
        let reopened = Relay()
        gate = ServiceGateViewModel(
            check: { try await serviceStatus.serviceStatus() },
            reminders: updateReminders,
            reopened: { [scans] in
                Task { await scans.uploadAll() }
                reopened.run()
            },
            fallbackStoreURL: storeURL,
            appName: "Servidores",
            maintenanceBanner: "En mantenimiento: lo que escanees se sube al terminar.",
            updateBanner: "Actualiza la app: lo que escanees se sube cuando actualices."
        )
        // El plazo de un cobro sin confirmar se mide con la hora de la entrada, que no va hacia atrás (la entrada se
        // arma después: la caja la tiene en cuanto existe).
        let permissionTime = PermissionTime()
        let charges = PendingCharges(
            store: chargeStore, session: staffSession, repository: staff, rosters: rosters, now: { [permissionTime] in permissionTime.now() }
        )
        self.charges = charges
        // El plazo de 30 días de lo de otra cuenta: solo con la hora del servidor medida en esta sesión de la app (el
        // reloj del teléfono puede mentir); se vuelve a revisar cuando contesta `staffMe`.
        let serverClock = ServerClock()
        self.serverClock = serverClock
        let others = OthersPendingViewModel(
            presence: presenceStore, scans: scans, charges: charges, session: staffSession,
            serverNow: { [serverClock] in serverClock.serverNow() }
        )
        self.others = others
        scans.serverTimeAnswered = { [serverClock] serverTime, requestedAt, answeredAt in
            serverClock.noted(serverTime: serverTime, requestedAt: requestedAt, answeredAt: answeredAt)
        }
        let entry = StaffEntryViewModel(
            repository: staff,
            account: StaffAccount(account: account),
            session: staffSession,
            rosters: rosters,
            savedProfile: savedProfile,
            unsentScans: { [scans] in
                _ = scans.version
                return scans.pendingTotal
            },
            unconfirmedCharges: { [charges] in charges.count },
            // El servidor contestó mis permisos: lo retenido por permiso donde volví a tener Entrada se sube. Sin
            // esperar: la entrada no se detiene por la subida.
            serverAnswered: { [scans, others] profile, date in
                Task { await scans.permissionsAnswered(profile, at: date) }
                // Ya hay hora del servidor: lo de otra cuenta se puede revisar.
                Task { await others.refresh() }
            },
            serverClock: serverClock
        )
        self.entry = entry
        reopened.action = { [entry] in Task { await entry.serviceReopened() } }
        permissionTime.entry = entry
        // La huella de mi Entrada en un evento, para no reenviar un desacuerdo que se repetiría igual.
        scans.checkinFingerprint = { [entry] eventId in
            entry.profile?.event(eventId)?.checkinFingerprint(at: entry.permissionTime())
        }
    }

    /// La app de verdad: la API, Supabase Auth y Firebase.
    convenience init(live services: LiveServices) {
        self.init(
            session: services.session,
            nonces: services.nonces,
            notifications: services.push,
            account: AccountFeature.liveRepository(api: services.api),
            serviceStatus: AccountFeature.liveServiceStatus(api: services.api),
            updateReminders: AccountFeature.updateReminders(),
            storeURL: AppInfo.storeURL,
            staff: StaffFeature.liveRepository(api: services.api),
            rosterStore: StaffFeature.rosterStore(directory: ProtectedFiles.supportDirectory("Rosters")),
            profileStore: StaffFeature.profileStore(directory: ProtectedFiles.supportDirectory("Staff")),
            scanStore: StaffFeature.scanStore(directory: ProtectedFiles.supportDirectory("Scans")),
            chargeStore: StaffFeature.chargeStore(directory: ProtectedFiles.supportDirectory("Charges")),
            presenceStore: StaffFeature.accountPresence(),
            crypto: StaffFeature.ticketCrypto,
            deviceId: Installation.id,
            siteURL: AppInfo.siteURL,
            allowsDevToken: AppInfo.allowsDevToken,
            legal: AppInfo.legal
        )
        services.gates.gate = gate
        // Lo guardado sin sesión era de una sesión que ya terminó (salvo antes del primer desbloqueo). De las entradas
        // marcadas solo se borra lo que ya tiene respuesta: lo pendiente espera a su cuenta.
        let rosters = rosters
        let savedProfile = savedProfile
        let scans = scans
        let charges = charges
        let others = others
        let protectedData = services.isProtectedDataAvailable
        Task {
            await rosters.launched(protectedDataAvailable: protectedData)
            await savedProfile.launched(protectedDataAvailable: protectedData)
            await scans.launched(protectedDataAvailable: protectedData)
            await scans.refreshCounts()
            // Los cobros sin confirmar de esta cuenta, para contarlos en «Mi cuenta».
            await charges.loadAll()
            // Esta cuenta está en el teléfono; lo de otra que ya no entra se puede descartar.
            if protectedData { await others.refresh() }
        }
    }

    // MARK: - View models

    func makeToday() -> TodayViewModel {
        TodayViewModel(
            repository: staff,
            session: staffSession,
            profile: { [entry] in entry.profile },
            source: { [entry] in entry.source },
            refresh: { [entry] in await entry.recheck() },
            permissions: notifications,
            clock: serverClock
        )
    }

    /// «Eventos»: de lo que la entrada ya pidió; jalar para refrescar vuelve a pedir mis permisos.
    func makeEvents() -> StaffEventsViewModel {
        StaffEventsViewModel(profile: { [entry] in entry.profile }, refresh: { [entry] in await entry.recheck() })
    }

    func makeEvent(id: String) -> StaffEventViewModel {
        StaffEventViewModel(
            eventId: id, repository: staff, rosters: rosters, charges: charges, session: staffSession, profile: { [entry] in entry.profile }
        )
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

    /// Un registro de la lista: se le puede cobrar con Taquilla que lo alcanza y con red, y se vuelve a leer de la lista
    /// guardada cuando cambia.
    func makeRosterEntry(eventId: String, registration: RosterRegistration, sessions: [StaffSession]) -> RosterEntryViewModel {
        let day = registration.sessionId.flatMap { id in sessions.first { $0.id == id }?.dayId }
        return RosterEntryViewModel(
            registration: registration,
            sessions: sessions,
            canCollect: { [entry, connectivity] in
                connectivity.isOnline
                    && (entry.profile?.event(eventId)?.canCollect(sessionId: registration.sessionId, sessionDayId: day, at: entry.permissionTime()) ?? false)
            },
            latest: { [entry, rosters] in
                guard let scope = entry.profile?.event(eventId)?.checkinScope(at: entry.permissionTime()) else { return nil }
                return await rosters.saved(eventId: eventId, scope: scope)?.registrations.first { $0.id == registration.id }
            }
        )
    }

    /// Cambia cuando cambia la lista guardada del evento.
    func rosterKey(_ eventId: String) -> String {
        "\(rosters.version(of: eventId))"
    }

    /// Tengo Entrada en el evento ahora.
    func canCheckIn(_ eventId: String) -> Bool {
        entry.profile?.event(eventId)?.canCheckIn(at: entry.permissionTime()) ?? false
    }

    /// Vender en puerta (solo con red). Las funciones que ya se conocen (las de la pantalla del evento o, si no, las de
    /// las reglas guardadas del escáner) no se vuelven a pedir.
    func makeBoxOffice(eventId: String, sessions: [StaffSession]) -> BoxOfficeViewModel {
        BoxOfficeViewModel(
            eventId: eventId,
            repository: staff,
            charges: charges,
            knownSessions: { [scans] in
                guard sessions.isEmpty else { return sessions }
                return await scans.setup(eventId: eventId).rules?.sessions ?? []
            },
            session: staffSession,
            profile: { [entry] in entry.profile },
            isOnline: { [connectivity] in connectivity.isOnline }
        )
    }

    /// Cobrar lo que le falta a un registro (solo con red), con el día de su función (de las que se conocen).
    func makePayment(eventId: String, registration: RosterRegistration, sessions: [StaffSession]) -> CollectPaymentViewModel {
        let day = registration.sessionId.flatMap { id in sessions.first { $0.id == id }?.dayId }
        return makePayment(eventId: eventId, registration: registration, sessionDayId: day)
    }

    /// Cobrar lo que le falta a un registro (solo con red).
    func makePayment(eventId: String, registration: RosterRegistration, sessionDayId: String?) -> CollectPaymentViewModel {
        CollectPaymentViewModel(
            eventId: eventId,
            registration: registration,
            sessionDayId: sessionDayId,
            charges: charges,
            session: staffSession,
            profile: { [entry] in entry.profile },
            isOnline: { [connectivity] in connectivity.isOnline }
        )
    }

    func makeTotals(eventId: String) -> TotalsViewModel {
        TotalsViewModel(eventId: eventId, repository: staff, session: staffSession, profile: { [entry] in entry.profile })
    }

    func makeTeam(eventId: String) -> TeamViewModel {
        TeamViewModel(
            eventId: eventId,
            repository: staff,
            session: staffSession,
            profile: { [entry] in entry.profile },
            isOnline: { [connectivity] in connectivity.isOnline }
        )
    }

    /// Escanear en un evento: con la lista del evento para buscar y marcar a mano.
    func makeScanner(eventId: String) -> ScannerViewModel {
        ScannerViewModel(
            eventId: eventId,
            search: makeRoster(eventId: eventId),
            repository: staff,
            rosters: rosters,
            scans: scans,
            session: staffSession,
            profile: { [entry] in entry.profile },
            refreshProfile: { [entry] in await entry.askServer() },
            permissionTime: { [entry] in entry.permissionTime() },
            crypto: crypto,
            isOnline: { [connectivity] in connectivity.isOnline },
            clock: serverClock
        )
    }

    func makeScanHistory(eventId: String) -> ScanHistoryViewModel {
        ScanHistoryViewModel(eventId: eventId, scans: scans, session: staffSession, isOnline: { [connectivity] in connectivity.isOnline })
    }

    /// Hay entradas sin subir de otra cuenta en este teléfono (no se ven ni se suben con esta sesión), o en un archivo
    /// que esta versión no pudo leer: se avisa.
    var othersUnsentNotice: String? {
        _ = scans.version
        let parts = [ScanText.othersUnsent(scans.othersPending), scans.hasSetAside ? ScanText.setAside : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// El aviso de privacidad y los términos: los del servidor (`ServiceStatus`) y, mientras no lleguen, los de la app.
    private var legal: @MainActor () -> LegalLinks {
        { [gate, appLegal] in LegalLinks.resolve(server: gate.texts, app: appLegal) }
    }

    func makeSignIn() -> SignInViewModel {
        SignInViewModel(session: session, nonces: nonces, allowsDevToken: allowsDevToken, legal: legal)
    }

    func makeAccount() -> AccountViewModel {
        AccountViewModel(
            repository: account,
            session: session,
            signOutWarning: { [scans, charges] in
                _ = scans.version
                let parts = [
                    ScanText.unsentBeforeSignOut(scans.pendingTotal, setAside: scans.hasSetAside),
                    ChargeText.unconfirmedBeforeSignOut(charges.count),
                ].compactMap { $0 }
                return parts.isEmpty ? nil : parts.joined(separator: " ")
            },
            // Cada evento con un cobro sin confirmar: «Mi cuenta» lleva a él.
            pendingReviews: { [charges, entry] in
                charges.eventIds.map { eventId in
                    PendingReview(id: eventId, label: ChargeText.review(eventTitle: entry.profile?.event(eventId)?.title.localized))
                }
            },
            // Servidores no tiene «Más»: el aviso de privacidad va en «Mi cuenta».
            legal: legal
        )
    }
}

/// Si el teléfono tiene red, como lo dice `NetworkWatch` (la raíz lo pone al día). Aparte para que el contenedor no
/// importe `Network`.
@MainActor
@Observable
final class Connectivity {
    var isOnline = true
}

/// La hora que cuenta para mis permisos (la de la entrada de Servidores), para quien se arma antes que la entrada.
@MainActor
private final class PermissionTime {
    weak var entry: StaffEntryViewModel?

    func now() -> Date {
        entry?.permissionTime() ?? Date()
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
