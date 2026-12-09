import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Mi cuenta fija, para el correo.
private actor FixedAccount: StaffAccountRepository {
    private let me: Me?
    init(email: String?) {
        me = email.map { Me(personId: "p_1", name: "Daniel", email: $0, phone: nil) }
    }

    func me() async throws -> Me {
        guard let me else { throw AppError(.offline) }
        return me
    }
}

@MainActor
@Suite("Servidores: la entrada")
struct StaffEntryTests {
    private let session = FakeStaffSession()
    private let store = MemoryRosterStore()

    private func entry(_ repository: any StaffRepository, email: String? = "daniel@ejemplo.org") -> StaffEntryViewModel {
        StaffEntryViewModel(
            repository: repository,
            account: FixedAccount(email: email),
            session: session,
            rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository()),
            now: { december12 }
        )
    }

    // MARK: - Los tres estados

    @Test func withoutSessionItAsksToSignIn() async {
        session.isSignedIn = false
        let repository = FakeStaffRepository()
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .signedOut)
        #expect(await repository.meRequests == 0)
        #expect(model.profile == nil)
    }

    @Test func withPermissionsTheAppShows() async {
        let model = entry(FakeStaffRepository())
        #expect(model.stage == .loading)
        await model.load()
        #expect(model.stage == .ready)
        #expect(samePermissions(model.profile, .sample))
        #expect(model.name == "Daniel Ramírez")
        #expect(model.email == "daniel@ejemplo.org")
    }

    @Test func withoutPermissionsItExplainsAndShowsMyRequests() async {
        let decided = StaffAccessRequest(
            id: "rq_2", eventId: "ev_1", eventTitle: LocalizedText(es: "Obra de Navidad"), permission: .checkin,
            status: .rejected, createdAt: december12, decidedAt: december12
        )
        let repository = FakeStaffRepository(profile: profile([], requests: [decided]))
        let model = entry(repository, email: nil)
        await model.load()
        #expect(model.stage == .noAccess)
        #expect(model.profile == nil, "Sin permisos, la app no se ve")
        #expect(model.email == nil, "Sin cuenta que leer, no se inventa el correo")
        #expect(model.requests == [
            .init(id: "rq_2", title: "Entrada en Obra de Navidad", status: "Rechazada", detail: "Pedida el sábado 12 de diciembre", isPending: false),
        ])
        #expect(model.canRequestAccess)
    }

    @Test func aStaffNotificationRefreshesMyRequests() async {
        // «No se aprobó tu acceso a Obra de Navidad.»: la solicitud que se veía pendiente ya se decidió.
        func request(_ status: StaffAccessRequest.Status) -> StaffAccessRequest {
            StaffAccessRequest(
                id: "rq_2", eventId: "ev_1", eventTitle: LocalizedText(es: "Obra de Navidad"), permission: .checkin,
                status: status, createdAt: december12, decidedAt: status == .pending ? nil : december12
            )
        }
        let repository = FakeStaffRepository(profile: profile([], requests: [request(.pending)]))
        let model = entry(repository)
        await model.load()
        #expect(model.requests.map(\.status) == ["Pendiente"])
        await repository.setProfile(profile([], requests: [request(.rejected)]))
        // Otra clase de notificación no pregunta.
        await model.notificationArrived(PushDestination(kind: .announcement, refId: "an_1", link: nil))
        #expect(await repository.meRequests == 1)
        await model.notificationArrived(PushDestination(kind: .staff, refId: "ev_1", link: nil))
        #expect(await repository.meRequests == 2)
        #expect(model.requests.map(\.status) == ["Rechazada"])
    }

    @Test func aPermissionThatExpiresWithTheAppOpenIsNoAccess() async {
        let clock = Clock(december12)
        let expiring = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(60))])
        let model = StaffEntryViewModel(
            repository: FakeStaffRepository(profile: profile([expiring])), session: session,
            rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository()), now: { clock.now }
        )
        await model.load()
        #expect(model.stage == .ready)
        clock.now = december12.addingTimeInterval(61)
        #expect(model.stage == .noAccess, "Vence con el reloj del teléfono, sin esperar otra respuesta")
    }

    @Test func askingForAccessShowsItAsPendingAndDoesNotAskTwice() async {
        let repository = FakeStaffRepository(profile: profile([]))
        let model = entry(repository)
        await model.load()
        await model.requestAccess()
        #expect(await repository.accessRequests.map(\.eventId) == [nil])
        #expect(model.requestNotice?.hasPrefix("Solicitud enviada.") == true)
        #expect(model.hasPendingEntryRequest)
        #expect(!model.canRequestAccess)
        #expect(model.requests.first?.status == "Pendiente")
        #expect(model.requests.first?.title == "Entrar a Servidores")

        await model.requestAccess()
        #expect(await repository.accessRequests.count == 1)
    }

    @Test func aPendingRequestFromBeforeIsNotAskedAgain() async {
        let repository = FakeStaffRepository(profile: .noAccess)
        let model = entry(repository)
        await model.load()
        #expect(model.hasPendingEntryRequest)
        await model.requestAccess()
        #expect(await repository.accessRequests.isEmpty)
    }

    @Test func aFailedRequestSaysWhy() async {
        let repository = FakeStaffRepository(profile: profile([]))
        let model = entry(repository)
        await model.load()
        await repository.setFailure(AppError(.offline))
        await model.requestAccess()
        #expect(model.requestProblem == AppError(.offline).message)
        #expect(!model.hasPendingEntryRequest)
    }

    @Test func recheckingFindsNewPermissions() async {
        let repository = FakeStaffRepository(profile: profile([]))
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .noAccess)
        await repository.setProfile(.sample)
        await model.recheck()
        #expect(model.stage == .ready)
        #expect(!model.isRechecking)
    }

    @Test func aFailedLoadShowsTheErrorAndCanSignOut() async {
        let model = entry(FakeStaffRepository(failing: true))
        await model.load()
        #expect(model.stage == .failed(AppError(.offline)))
        await model.signOut()
        #expect(session.signOuts == 1)
        #expect(model.stage == .signedOut)
    }

    // MARK: - Perder permisos

    @Test func losingPermissionsGoesBackToNoAccessAndRemovesTheirLists() async {
        let saved = { (id: String) in
            StoredRoster(eventId: id, owner: "cuenta-1", scope: "event", registrations: [], since: december12, syncedAt: december12, ticketKeys: [])
        }
        await _ = store.save(saved("ev_play"))
        await _ = store.save(saved("ev_congress"))
        let repository = FakeStaffRepository()
        let model = entry(repository)
        await model.load()
        // Con Entrada solo en la obra: la lista del congreso (donde tengo Totales) no se guarda.
        #expect(await store.eventIds() == ["ev_play"])

        // Al volver al frente, me quitaron todo.
        await repository.setProfile(profile([]))
        await model.load()
        #expect(model.stage == .noAccess)
        #expect(await store.eventIds() == [])
    }

    // MARK: - Otra sesión

    @Test func whatArrivesWithAnotherSessionIsNotShown() async {
        let gated = GatedStaff()
        let model = entry(gated)
        // Se pide con una cuenta; cambia la cuenta y se pide otra vez; la respuesta vieja llega primero.
        let old = Task { await model.load() }
        await gated.me.requested()
        session.switchAccount()
        let current = Task { await model.load() }
        await gated.me.requested(2)
        await gated.me.answer(.sample)
        await old.value
        #expect(model.stage == .loading, "Los permisos de la otra cuenta no se muestran")
        #expect(model.profile == nil)
        await gated.me.answer(profile([]))
        await current.value
        #expect(model.stage == .noAccess)

        // Lo mismo con un error.
        let failing = Task { await model.load() }
        await gated.me.requested()
        session.switchAccount()
        let next = Task { await model.load() }
        await gated.me.requested(2)
        await gated.me.fail(AppError(.offline))
        await failing.value
        #expect(model.stage == .loading, "El error de la otra cuenta no se muestra")
        await gated.me.answer(.sample)
        await next.value
        #expect(model.stage == .ready)
    }

    @Test func aRequestAnsweredForAnotherSessionIsNotShown() async {
        let gated = GatedStaff()
        let model = entry(gated)
        let load = Task { await model.load() }
        await gated.me.requested()
        await gated.me.answer(profile([]))
        await load.value

        let ask = Task { await model.requestAccess() }
        await gated.request.requested()
        #expect(model.isRequesting)
        #expect(!model.canRequestAccess)
        let twice = Task { await model.requestAccess() }
        await settle()
        #expect(await gated.calls.count("request") == 1, "Un segundo toque no pide otra")
        session.switchAccount()
        await gated.request.answer(StaffAccessRequest(id: "rq", eventId: nil, eventTitle: nil, permission: nil, status: .pending, createdAt: december12, decidedAt: nil))
        await ask.value
        await twice.value
        #expect(model.requestNotice == nil)
    }
}

@MainActor
@Suite("Servidores: Hoy y Eventos")
struct StaffTodayTests {
    private let session = FakeStaffSession()

    @Test func todayAsksForTheChurchDateAndSaysWhatICanDo() async {
        let repository = FakeStaffRepository()
        let model = TodayViewModel(repository: repository, session: session, profile: { .sample }, now: { december12 })
        await model.load()
        #expect(await repository.assignmentRequests == [CalendarDay(year: 2026, month: 12, day: 12)])
        #expect(model.today == "Sábado 12 de diciembre")
        #expect(model.greeting == "Hola, Daniel")
        #expect(model.rows == [.init(id: "ev_play", title: "Obra de Navidad", when: "Función 6:00 p.m.", permissions: "Entrada · Taquilla", isCancelled: false)])
    }

    @Test func theChurchDateIsNotThePhoneDate() async {
        // 11 de diciembre a las 11:30 p.m. en Monterrey es 12 de diciembre en UTC: cuenta el 11.
        let late = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 23, minute: 30))!
        let repository = FakeStaffRepository()
        let model = TodayViewModel(repository: repository, session: session, profile: { .sample }, now: { late })
        await model.load()
        #expect(await repository.assignmentRequests == [CalendarDay(year: 2026, month: 12, day: 11)])
        #expect(model.state == .empty)
    }

    @Test func aCancelledEventAndSeveralFunctions() {
        let sessions = [18, 20].map { hour in
            StaffSession(id: "se_\(hour)", title: nil, startsAt: ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: hour))!, endsAt: nil, dayId: nil, cancelled: false)
        }
        let cancelled = StaffSession(id: "se_x", title: nil, startsAt: december12, endsAt: nil, dayId: nil, cancelled: true)
        let assignment = StaffAssignment(
            id: "ev", title: LocalizedText(es: "X"), startsOn: CalendarDay(december12), endsOn: CalendarDay(december12),
            cancelled: true, ticketing: .none, checkinMode: .singleUse, reentryAllowed: false, credentials: [], points: [],
            grants: [], days: [], sessions: sessions + [cancelled]
        )
        #expect(TodayViewModel.when(assignment) == "Funciones: 6:00 p.m. y 8:00 p.m.", "La función cancelada no cuenta")
        let byDay = StaffAssignment(
            id: "ev", title: LocalizedText(es: "X"), startsOn: CalendarDay(december12), endsOn: CalendarDay(december12),
            cancelled: false, ticketing: .none, checkinMode: .perDay, reentryAllowed: false, credentials: [], points: [],
            grants: [], days: [StaffDay(id: "d", date: CalendarDay(december12), startTime: "18:00", endTime: "22:30")], sessions: []
        )
        #expect(TodayViewModel.when(byDay) == "De 6:00 p.m. a 10:30 p.m.")
    }

    @Test func aCancelledLoadIsNotAnError() async {
        let gated = GatedStaff()
        let model = TodayViewModel(repository: gated, session: session, profile: { nil }, now: { december12 })
        let cancelled = Task { await model.load() }
        await gated.assignments.requested()
        cancelled.cancel()
        await gated.assignments.fail(CancellationError())
        await cancelled.value
        #expect(model.state == .loading)
        #expect(model.greeting == "Hola")

        let failed = Task { await model.load() }
        await gated.assignments.requested()
        await gated.assignments.fail(AppError(.offline))
        await failed.value
        #expect(model.state.error?.reason == .offline)
    }

    @Test func aLoadForAnotherSessionDoesNotStopNorShowUp() async {
        let gated = GatedStaff()
        let model = TodayViewModel(repository: gated, session: session, profile: { nil }, now: { december12 })
        let old = Task { await model.load() }
        await gated.assignments.requested()
        session.switchAccount()
        // La carga vieja sigue en camino: la nueva se pide igual.
        let current = Task { await model.load() }
        await gated.assignments.requested(2)
        await gated.assignments.answer([.sample])
        await old.value
        #expect(model.rows.isEmpty, "Lo de la otra cuenta no se muestra")
        await gated.assignments.answer([])
        await current.value
        #expect(model.state == .empty)
    }

    @Test func aSecondLoadForTheSameSessionIsNotAsked() async {
        let gated = GatedStaff()
        let model = TodayViewModel(repository: gated, session: session, profile: { nil }, now: { december12 })
        let first = Task { await model.load() }
        await gated.assignments.requested()
        let second = Task { await model.load() }
        await settle()
        #expect(await gated.calls.count("assignments") == 1)
        await gated.assignments.answer([.sample])
        await first.value
        await second.value
        #expect(model.rows.map(\.id) == ["ev_play"])
    }

    @Test func yesterdaysEventsAreNotShownAsTodays() async {
        let clock = Clock(december12)
        let repository = FakeStaffRepository()
        let model = TodayViewModel(repository: repository, session: session, profile: { .sample }, now: { clock.now })
        let key = model.reloadKey
        await model.load()
        #expect(model.rows.map(\.id) == ["ev_play"])
        // La app sigue abierta al día siguiente.
        clock.now = december12.addingTimeInterval(24 * 3_600)
        #expect(model.rows.isEmpty, "La fecha de hoy con los eventos de ayer, no")
        #expect(model.state == .loading)
        #expect(model.reloadKey != key, "La pantalla vuelve a cargar")
        await model.load()
        #expect(await repository.assignmentRequests.last == CalendarDay(year: 2026, month: 12, day: 13))
        #expect(model.state == .empty)
    }

    @Test func withTheAppOpenAChangeOfDateReloads() async {
        let clock = Clock(december12)
        let ticks = Gate<Void>()
        let repository = FakeStaffRepository()
        let model = TodayViewModel(
            repository: repository, session: session, profile: { .sample }, now: { clock.now },
            sleep: { _ in try await ticks.wait() }
        )
        await model.load()
        let keeping = Task { await model.keepCurrent() }
        await ticks.requested()
        await ticks.answer(())
        await ticks.requested()
        #expect(await repository.assignmentRequests.count == 1, "El mismo día no vuelve a pedir")
        clock.now = december12.addingTimeInterval(24 * 3_600)
        await ticks.answer(())
        await ticks.requested()
        #expect(await repository.assignmentRequests.count == 2)
        keeping.cancel()
        await ticks.fail(CancellationError())
        await keeping.value
    }

    @Test func pullingAlsoAsksForMyPermissions() async {
        var asked = 0
        let model = TodayViewModel(repository: FakeStaffRepository(), session: session, profile: { .sample }, refresh: { asked += 1 }, now: { december12 })
        await model.refresh()
        #expect(asked == 1)
        #expect(model.rows.count == 1)
    }

    @Test func withoutConnectionTodaysEventsComeFromMyPermissions() async {
        let today = staffEvent("ev_today", grants: [grant(.checkin)])
        let later = staffEvent("ev_later", grants: [grant(.checkin)], startsOn: CalendarDay(year: 2026, month: 12, day: 20))
        let model = TodayViewModel(
            repository: FakeStaffRepository(failing: true), session: session, profile: { profile([later, today]) }, now: { december12 }
        )
        await model.load()
        #expect(model.isOffline)
        #expect(model.rows == [.init(id: "ev_today", title: "Obra de Navidad", when: nil, permissions: "Entrada", isCancelled: false)])

        let failing = TodayViewModel(repository: FakeStaffRepository(failing: true), session: session, profile: { nil }, now: { december12 })
        await failing.load()
        #expect(failing.state.error == AppError(.offline), "Sin permisos que leer, el error")
    }

    @Test func todaysEventsOfThePreviousSessionAreNotShown() async {
        let model = TodayViewModel(repository: FakeStaffRepository(), session: session, profile: { .sample }, now: { december12 })
        await model.load()
        #expect(!model.rows.isEmpty)
        session.switchAccount()
        #expect(model.rows.isEmpty)
    }

    @Test func notificationsAreOfferedWhileNotAsked() async {
        let permissions = FixedNotificationPermissions(.notDetermined)
        let model = TodayViewModel(repository: FakeStaffRepository(), session: session, profile: { nil }, permissions: permissions)
        #expect(model.offersNotifications)
        await model.requestNotifications()
        #expect(permissions.requestCount == 1)
        #expect(!model.offersNotifications)
        #expect(!TodayViewModel(repository: FakeStaffRepository(), session: session, profile: { nil }, permissions: FixedNotificationPermissions(.unknown)).offersNotifications)
    }

    @Test func myEventsUpcomingFirstThenPast() async {
        let upcoming = staffEvent("ev_later", grants: [grant(.checkin)], startsOn: CalendarDay(year: 2027, month: 1, day: 22), endsOn: CalendarDay(year: 2027, month: 1, day: 24))
        let today = staffEvent("ev_today", grants: [grant(.checkin), grant(.totals)])
        let past = staffEvent("ev_past", grants: [grant(.boxOffice)], startsOn: CalendarDay(year: 2026, month: 11, day: 1))
        let expired = staffEvent("ev_gone", grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(-1))])
        var refreshed = 0
        let model = StaffEventsViewModel(profile: { profile([upcoming, past, today, expired]) }, refresh: { refreshed += 1 }, now: { december12 })
        #expect(model.rows.map(\.id) == ["ev_today", "ev_later", "ev_past"], "Sin permisos vigentes no se muestra")
        #expect(model.rows[0].permissions == "Entrada · Totales")
        #expect(model.rows[1].dates == "Viernes 22 de enero al domingo 24 de enero")
        #expect(model.rows[2].hasEnded)
        #expect(!model.rows[0].hasEnded)
        await model.refresh()
        #expect(refreshed == 1)
    }
}

@MainActor
@Suite("Servidores: la entrada sin red y lo que vence")
struct StaffEntryOfflineTests {
    private let session = FakeStaffSession()
    private let lists = MemoryRosterStore()
    private let profiles = MemoryProfileStore()
    private let clock = Clock(december12)

    private func entry(_ repository: any StaffRepository, rosters: OfflineRosters? = nil) -> StaffEntryViewModel {
        let clock = clock
        return StaffEntryViewModel(
            repository: repository,
            session: session,
            rosters: rosters ?? OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()),
            savedProfile: OfflineProfile(store: profiles, session: session),
            now: { clock.now }
        )
    }

    private func savedList(_ eventId: String = "ev_1", scope: String = "event") async {
        await _ = lists.save(StoredRoster(
            eventId: eventId, owner: "cuenta-1", scope: scope, registrations: [registration("r_1")],
            since: december12, syncedAt: december12, ticketKeys: []
        ))
    }

    // MARK: - Arranque en frío sin red (B2)

    @Test func eachAnswerIsSavedAndWithoutConnectionTheAppEntersWithIt() async {
        let repository = FakeStaffRepository()
        await entry(repository).load()
        #expect(await profiles.contents?.profile == .sample, "Lo que contestó el servidor, con sus vencimientos")
        #expect(await profiles.contents?.owner == "cuenta-1")

        // Otro arranque, tres horas después y sin red.
        clock.now = december12.addingTimeInterval(3 * 3_600)
        await repository.setFailure(AppError(.offline))
        let cold = entry(repository)
        await cold.load()
        #expect(cold.stage == .ready)
        #expect(samePermissions(cold.profile, .sample))
        #expect(cold.source == .saved(at: december12))
        #expect(cold.offlineNotice == "Sin conexión · permisos de hace 3 h")
        #expect(cold.profile?.ticketKeys == StaffProfile.sample.ticketKeys, "Las llaves, para escanear sin red")

        // Vuelve la red.
        await repository.setFailure(nil)
        await cold.load()
        #expect(cold.source == .server)
        #expect(cold.offlineNotice == nil)
    }

    @Test func aServerFailureOrMaintenanceAlsoUseWhatIsSaved() async {
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        for error in [AppError(.failed), AppError(.failed, code: "internal_error"), AppError(.maintenance, code: "maintenance"), AppError(.sessionUnverified)] {
            let repository = FakeStaffRepository()
            await repository.setFailure(error)
            let model = entry(repository)
            await model.load()
            #expect(model.stage == .ready, "\(error)")
        }
    }

    /// Mantenimiento y versión obligatoria no tapan lo que funciona sin red: se entra con lo guardado y la compuerta
    /// avisa arriba. Sin nada guardado, no hay con qué trabajar: se tapa.
    @Test func maintenanceAndARequiredVersionEnterWithWhatIsSaved() async {
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        for error in [AppError(.maintenance, code: "maintenance"), AppError(.updateRequired, code: "update_required")] {
            let repository = FakeStaffRepository()
            await repository.setFailure(error)
            let model = entry(repository)
            await model.load()
            #expect(model.stage == .ready, "\(error)")
            #expect(model.worksWithoutServer, "\(error)")
            #expect(model.offlineNotice?.hasPrefix("Permisos guardados de") == true, "Sin «Sin conexión»: la compuerta dice qué pasa")
        }
        let offline = FakeStaffRepository()
        await offline.setFailure(AppError(.offline))
        let withoutSignal = entry(offline)
        await withoutSignal.load()
        #expect(withoutSignal.offlineNotice?.hasPrefix("Sin conexión") == true)
    }

    /// Al destaparse la compuerta, la entrada que se veía con lo guardado (o con un error) vuelve a pedir mis permisos;
    /// la que ya tiene la respuesta del servidor no.
    @Test func whenTheGateReopensWhatIsSavedIsAskedAgain() async {
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        let repository = FakeStaffRepository()
        await repository.setFailure(AppError(.maintenance, code: "maintenance"))
        let model = entry(repository)
        await model.load()
        #expect(model.offlineNotice?.hasPrefix("Permisos guardados de") == true)
        await repository.setFailure(nil)
        let asked = await repository.meRequests
        await model.serviceReopened()
        #expect(await repository.meRequests == asked + 1)
        #expect(model.source == .server)
        #expect(model.offlineNotice == nil)

        await model.serviceReopened()
        #expect(await repository.meRequests == asked + 1, "Ya es la respuesta del servidor")

        let failing = FakeStaffRepository()
        await failing.setFailure(AppError(.maintenance, code: "maintenance"))
        let withoutSaved = StaffEntryViewModel(
            repository: failing, session: session,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        )
        await withoutSaved.load()
        #expect(withoutSaved.stage == .failed(AppError(.maintenance, code: "maintenance")))
        await failing.setFailure(nil)
        await withoutSaved.serviceReopened()
        #expect(withoutSaved.stage == .ready, "El error se va")
    }

    @Test func whenTheGateReopensWithoutASessionNothingIsAsked() async {
        let repository = FakeStaffRepository()
        let model = entry(repository)
        session.isSignedIn = false
        await model.serviceReopened()
        #expect(await repository.meRequests == 0)
        #expect(model.stage == .signedOut)
    }

    @Test func withNothingSavedThereIsNothingToWorkWith() async {
        let repository = FakeStaffRepository()
        await repository.setFailure(AppError(.maintenance, code: "maintenance"))
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .failed(AppError(.maintenance, code: "maintenance")))
        #expect(!model.worksWithoutServer, "Sin perfil guardado: la compuerta tapa")
    }

    @Test func authUnavailableIsAServerThatDidNotAnswer() async {
        // HTTP 503 `auth_unavailable`: la API no pudo comprobar el token. No dice nada de mis permisos ni de la sesión:
        // se entra con lo guardado, como sin red.
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        let error = APIError.server([ServerError(message: "No se pudo verificar.", code: "auth_unavailable")])
        #expect(StaffEntryViewModel.serverDidNotAnswer(error))
        let repository = FakeStaffRepository()
        await repository.setFailure(error)
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .ready)
        #expect(model.source == .saved(at: december12))
        #expect(session.isSignedIn)
    }

    @Test func anAnswerThatSaysSomethingDoesNotUseWhatIsSaved() async {
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        for error in [AppError(.unauthenticated, code: "unauthenticated"), AppError(.failed, code: "permission_denied")] {
            let repository = FakeStaffRepository()
            await repository.setFailure(error)
            let model = entry(repository)
            await model.load()
            #expect(model.stage == .failed(error), "\(error)")
        }
    }

    @Test func withoutConnectionAndNothingSavedItIsTheError() async {
        let model = entry(FakeStaffRepository(failing: true))
        await model.load()
        #expect(model.stage == .failed(AppError(.offline)))
    }

    @Test func anotherAccountsSavedProfileIsNotUsed() async {
        await _ = profiles.save(StoredStaffProfile(owner: "otra-cuenta", profile: .sample, savedAt: december12))
        let model = entry(FakeStaffRepository(failing: true))
        await model.load()
        #expect(model.stage == .failed(AppError(.offline)))
        #expect(await profiles.contents == nil, "Se borra sin mostrarse")
    }

    // MARK: - Lo que vence sin red (C1)

    @Test func expiredAMinuteAgoWithoutConnectionIsNotShownButTheFileStays() async {
        let expiring = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(3_600))])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([expiring]), savedAt: december12))
        await savedList()
        clock.now = december12.addingTimeInterval(3_660)
        let repository = FakeStaffRepository(failing: true)
        let rosters = OfflineRosters(store: lists, session: session, repository: repository)
        let model = entry(repository, rosters: rosters)
        await model.load()
        #expect(model.stage == .noAccess, "No se ofrece un permiso vencido")
        #expect(await lists.eventIds() == ["ev_1"], "Un reloj adelantado unos minutos no borra la lista")

        // Ni la lista ni la búsqueda: la pantalla de la lista ya no la muestra.
        let clock = clock
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: repository, rosters: rosters, session: session,
            profile: { profile([expiring]) }, now: { clock.now }
        )
        await list.load()
        list.query = "ana"
        #expect(list.rows.isEmpty)
        #expect(!list.canSearchServer)
    }

    @Test func expiredMoreThanADayAgoWithoutConnectionIsRemoved() async {
        let expiring = staffEvent(grants: [grant(.checkin, expiresAt: december12)])
        let other = staffEvent("ev_2", grants: [grant(.checkin)])
        // Se guardó una hora antes de que venciera.
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([expiring, other]), savedAt: december12.addingTimeInterval(-3_600)))
        await savedList()
        await savedList("ev_2")
        clock.now = december12.addingTimeInterval(25 * 3_600)
        await entry(FakeStaffRepository(failing: true)).load()
        #expect(await lists.eventIds() == ["ev_2"])
    }

    @Test func whenTheServerAnswersWithoutThePermissionItIsRemoved() async {
        await savedList()
        let model = entry(FakeStaffRepository(profile: profile([staffEvent(grants: [grant(.totals)])])))
        await model.load()
        #expect(await lists.eventIds() == [])
    }

    @Test func aClockAheadThenTheServerConfirmsThePermissionAndTheListIsBackWithoutDownloading() async {
        // El permiso vence a las 13:00 (en el servidor todavía no); el teléfono va 5 min adelantado.
        let expires = december12.addingTimeInterval(3_600)
        let event = staffEvent(grants: [grant(.checkin, expiresAt: expires)])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([event]), savedAt: december12))
        await savedList()
        clock.now = expires.addingTimeInterval(300)
        let repository = FakeStaffRepository(profile: profile([event]))
        await repository.setFailure(AppError(.offline))
        let rosters = OfflineRosters(store: lists, session: session, repository: repository)
        let model = entry(repository, rosters: rosters)
        let clock = clock
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: repository, rosters: rosters, session: session,
            profile: { model.profile }, now: { clock.now }
        )

        await model.load()
        await list.load()
        #expect(list.rows.isEmpty, "Sin red, vencido según el teléfono")

        // El servidor contesta: el permiso sigue vigente.
        await repository.setFailure(nil)
        await model.load()
        #expect(model.stage == .ready)
        await list.load()
        #expect(list.rows.map(\.id) == ["r_1"], "Vuelve a verse")
        #expect(await repository.rosterRequests.isEmpty, "Sin bajarla de nuevo")
        #expect(await lists.eventIds() == ["ev_1"])
    }

    // MARK: - Segunda revisión del PR #10

    @Test func aFailedReloadKeepsWhatTheServerConfirmed() async {
        // El permiso vence a las 13:00 del servidor; el teléfono va adelantado y marca 13:05.
        let expires = december12.addingTimeInterval(3_600)
        let event = staffEvent(grants: [grant(.checkin, expiresAt: expires)])
        clock.now = expires.addingTimeInterval(300)
        let repository = FakeStaffRepository(profile: profile([event]), registrations: [registration("r_1")])
        let rosters = OfflineRosters(store: lists, session: session, repository: repository)
        let model = entry(repository, rosters: rosters)
        await model.load()
        #expect(model.stage == .ready)
        let clock = clock
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: repository, rosters: rosters, session: session,
            profile: { model.profile }, now: { clock.now }
        )
        await list.refresh()
        #expect(list.rows.count == 1)

        // En la puerta se va la señal y la app vuelve al frente.
        await repository.setFailure(AppError(.offline))
        await model.load()
        #expect(model.stage == .ready, "Lo que el servidor dio por vigente sigue contando hasta su siguiente respuesta")
        #expect(model.source == .saved(at: expires.addingTimeInterval(300)), "Solo cambia de dónde viene")
        #expect(model.offlineNotice == "Sin conexión · permisos de hace un momento")
        #expect(list.rows.count == 1)
    }

    @Test func evenIfItCouldNotBeSavedAFailedReloadKeepsWhatTheServerConfirmed() async {
        await profiles.setFailures(save: true)
        let repository = FakeStaffRepository(profile: profile([staffEvent(grants: [grant(.checkin)])]))
        let model = entry(repository)
        await model.load()
        await repository.setFailure(AppError(.offline))
        clock.now = december12.addingTimeInterval(600)
        await model.load()
        #expect(model.stage == .ready)
        #expect(model.source == .saved(at: december12), "Lo de esta sesión, aunque el teléfono no lo tenga guardado")
        #expect(model.offlineNotice == "Sin conexión · permisos de hace 10 min")
    }

    @Test func otherScreensAlsoCompareAgainstTheLatestTimeSeen() async {
        // Entrada hasta la 1:00 p.m. y Totales sin vencimiento; ya se vio a las 2:00 p.m.
        let event = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(3_600)), grant(.totals)])
        await _ = profiles.save(StoredStaffProfile(
            owner: "cuenta-1", profile: profile([event]), savedAt: december12, seenAt: december12.addingTimeInterval(2 * 3_600)
        ))
        await savedList()
        // Con el reloj atrasado a las 12:30, la app entra (por Totales); la pantalla del evento usa su propio reloj.
        clock.now = december12.addingTimeInterval(1_800)
        let rosters = OfflineRosters(store: lists, session: session, repository: FakeStaffRepository(failing: true))
        let model = entry(FakeStaffRepository(failing: true), rosters: rosters)
        await model.load()
        #expect(model.stage == .ready)
        let clock = clock
        let screen = StaffEventViewModel(
            eventId: "ev_1", repository: FakeStaffRepository(failing: true), rosters: rosters, session: session,
            profile: { model.profile }, now: { clock.now }
        )
        #expect(!screen.canCheckIn, "La Entrada vencida no revive con el reloj atrasado")
        await screen.open()
        #expect(screen.roster == nil)
    }

    @Test func atAColdStartWhatIsSavedCountsAsTheServerSaidThen() async {
        // El servidor lo dio por vigente cuando el teléfono, adelantado, ya marcaba su vencimiento.
        let expires = december12.addingTimeInterval(-300)
        let event = staffEvent(grants: [grant(.checkin, expiresAt: expires)])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([event]), savedAt: december12))
        clock.now = december12.addingTimeInterval(600)
        let model = entry(FakeStaffRepository(failing: true))
        await model.load()
        #expect(model.stage == .ready)
    }

    @Test func loadsAskedWhileOneIsInFlightAreJoinedAndAskedOnceMore() async {
        let gated = GatedStaff()
        let model = entry(gated)
        let loads = (0 ..< 5).map { _ in Task { await model.load() } }
        await gated.me.requested()
        await settle()
        #expect(await gated.calls.count("me") == 1, "Las demás se juntan a la que va en camino")
        await gated.me.answer(profile([staffEvent(grants: [grant(.checkin)])]))
        await gated.me.requested()
        #expect(await gated.calls.count("me") == 2, "Al terminar se pide una vez más")
        await gated.me.answer(profile([staffEvent(grants: [grant(.checkin)])]))
        for load in loads { await load.value }
        await settle()
        #expect(await gated.calls.count("me") == 2)
        #expect(model.stage == .ready)
    }

    @Test func anOlderFailureDoesNotOverwriteANewerAnswer() async {
        let gated = GatedStaff()
        let model = entry(gated)
        let first = Task { await model.load() }
        await gated.me.requested()
        await gated.me.answer(profile([staffEvent(grants: [grant(.checkin)])]))
        await first.value

        // Al volver al frente la red está muerta (esa petición se queda colgada); vuelve la red y se pide otra.
        clock.now = december12.addingTimeInterval(600)
        let hanging = Task { await model.load() }
        await gated.me.requested()
        let fresh = Task { await model.load() }
        await settle()
        #expect(await gated.calls.count("me") == 2, "No sale otra mientras una va en camino")
        // Vence la colgada; se pide una vez más, y esa contesta.
        await gated.me.fail(AppError(.offline))
        await gated.me.requested()
        await gated.me.answer(profile([staffEvent(grants: [grant(.checkin), grant(.boxOffice)])]))
        await hanging.value
        await fresh.value
        #expect(model.source == .server)
        #expect(model.offlineNotice == nil)
        #expect(model.profile?.event("ev_1")?.permissions(at: clock.now) == [.checkin, .boxOffice])
    }

    @Test func withoutAccessFromWhatIsSavedItSaysThereIsNoConnection() async {
        let expiring = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(3_600))])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([expiring]), savedAt: december12))
        clock.now = december12.addingTimeInterval(2 * 3_600)
        let model = entry(FakeStaffRepository(failing: true))
        await model.load()
        #expect(model.stage == .noAccess)
        #expect(model.noAccessOfflineNotice == "Sin conexión: no pudimos revisar tus permisos.")

        // Si el servidor contestó que no hay permisos, no.
        let answered = entry(FakeStaffRepository(profile: profile([])))
        await answered.load()
        #expect(answered.stage == .noAccess)
        #expect(answered.noAccessOfflineNotice == nil)
    }

    @Test func aClockMovedBackDoesNotReviveAnExpiredPermissionNorRejuvenateWhatIsSaved() async {
        // Guardado a mediodía con Entrada hasta la 1:00 p.m.; son las 2:00 p.m.: vencido.
        let event = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(3_600))])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([event]), savedAt: december12))
        clock.now = december12.addingTimeInterval(2 * 3_600)
        let repository = FakeStaffRepository(failing: true)
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .noAccess)

        // Alguien atrasa el reloj a las 12:30 (entre lo guardado y el vencimiento) y la app vuelve al frente.
        clock.now = december12.addingTimeInterval(1_800)
        await model.load()
        #expect(model.stage == .noAccess, "Ya se vio vencido: no revive")
        #expect(model.offlineNotice == "Sin conexión · permisos de hace 2 h", "Ni rejuvenece")

        // Y a ayer (antes de lo guardado), en otro arranque.
        clock.now = december12.addingTimeInterval(-24 * 3_600)
        let cold = entry(repository)
        await cold.load()
        #expect(cold.stage == .noAccess)
        #expect(cold.offlineNotice == "Sin conexión · permisos de hace 2 h")
    }

    @Test func askingTheServerSaysWhetherItAnswered() async {
        // El escáner pide mis permisos por una llave que no tiene: solo si el servidor contestó, lo que no traiga es que
        // no lo da.
        let repository = FakeStaffRepository()
        let model = entry(repository)
        #expect(await model.askServer())
        for error in [AppError(.offline), AppError(.failed, code: "internal_error")] {
            await repository.setFailure(error)
            #expect(await model.askServer() == false, "\(error)")
            #expect(model.stage == .ready, "Sigue con lo que tenía")
        }
    }

    @Test func theScannerCountsWithTheSameTimeAsTheEntryAndItIsSaved() async {
        let model = entry(FakeStaffRepository())
        await model.load()
        clock.now = december12.addingTimeInterval(3_600)
        #expect(model.permissionTime() == december12.addingTimeInterval(3_600))
        clock.now = december12
        #expect(model.permissionTime() == december12.addingTimeInterval(3_600), "No va hacia atrás")
        await model.noteTime()
        #expect(await profiles.contents?.seenAt == december12.addingTimeInterval(3_600), "Se guarda con mis permisos")
    }

    @Test func goingToTheBackgroundNotesTheTime() async {
        let event = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(3_600))])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([event]), savedAt: december12))
        clock.now = december12.addingTimeInterval(1_800)
        let repository = FakeStaffRepository(failing: true)
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .ready)
        // Con la app abierta pasa la 1:00 p.m. y se va al fondo; ahí atrasan el reloj.
        clock.now = december12.addingTimeInterval(2 * 3_600)
        await model.noteTime()
        #expect(await profiles.contents?.seenAt == december12.addingTimeInterval(2 * 3_600))
        clock.now = december12.addingTimeInterval(1_800)
        await entry(repository).load()
        #expect(model.stage == .noAccess)
    }

    @Test func whatIsSavedServesForSevenDaysAndThenAsksForConnection() async {
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        await savedList("ev_play", scope: "session:se_1")
        let repository = FakeStaffRepository(failing: true)
        clock.now = december12.addingTimeInterval(6 * 86_400 + 23 * 3_600)
        let model = entry(repository)
        await model.load()
        #expect(model.stage == .ready, "6 días y 23 horas: todavía sirve")
        #expect(await lists.eventIds() == ["ev_play"])

        clock.now = december12.addingTimeInterval(7 * 86_400 + 60)
        await model.load()
        #expect(model.stage == .failed(AppError(.offline)))
        #expect(model.failureMessage == "Hace más de 7 días que no podemos revisar tus permisos. Conéctate para seguir.")
        #expect(await lists.eventIds() == [], "Se borran las listas de la cuenta")
        #expect(await profiles.contents == nil)

        // Otro arranque, igual de viejo: tampoco.
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        let cold = entry(repository)
        await cold.load()
        #expect(cold.stage == .failed(AppError(.offline)))
    }

    @Test func theDayRuleKeepsAnEventWhereAnotherCheckinIsInForce() async {
        let event = staffEvent(grants: [grant(.checkin, dayId: "d_1", expiresAt: december12), grant(.checkin, dayId: "d_2")])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([event]), savedAt: december12.addingTimeInterval(-3_600)))
        await savedList(scope: "day:d_1,day:d_2")
        clock.now = december12.addingTimeInterval(25 * 3_600)
        await entry(FakeStaffRepository(failing: true)).load()
        #expect(await lists.eventIds() == ["ev_1"], "Me queda Entrada el otro día")
    }

    @Test func whenTheNetworkIsBackTodayReloads() async {
        let repository = FakeStaffRepository(profile: profile([staffEvent(grants: [grant(.checkin)])]))
        let model = entry(repository)
        await model.load()
        await repository.setFailure(AppError(.offline))
        await model.load()
        let clock = clock
        let today = TodayViewModel(
            repository: repository, session: session, profile: { model.profile }, source: { model.source },
            refresh: { await model.recheck() }, now: { clock.now }
        )
        await today.load()
        #expect(today.isOffline)
        let key = today.reloadKey
        // Vuelve la red: la raíz vuelve a pedir mis permisos.
        await repository.setFailure(nil)
        await model.load()
        #expect(today.reloadKey != key, "«Hoy» vuelve a cargar")
        await today.load()
        #expect(!today.isOffline)
    }

    // MARK: - Revisión del PR #10

    @Test func askingForAccessDoesNotOverwriteNewerPermissions() async {
        let gated = GatedStaff()
        let model = entry(gated)
        let first = Task { await model.load() }
        await gated.me.requested()
        await gated.me.answer(profile([]))
        await first.value
        #expect(model.stage == .noAccess)

        let asking = Task { await model.requestAccess() }
        await gated.request.requested()
        // Mientras tanto me dan permisos y la app vuelve al frente.
        let reload = Task { await model.load() }
        await gated.me.requested()
        await gated.me.answer(profile([staffEvent(grants: [grant(.checkin)])]))
        await reload.value
        #expect(model.stage == .ready)
        await gated.request.answer(StaffAccessRequest(id: "rq", eventId: nil, eventTitle: nil, permission: nil, status: .pending, createdAt: december12, decidedAt: nil))
        await asking.value
        #expect(model.stage == .ready, "La solicitud se suma a los permisos de ahora")
        #expect(model.requests.map(\.id) == ["rq"])
    }

    @Test func theProfileOfThePreviousSessionIsNotShown() async {
        let model = entry(FakeStaffRepository())
        await model.load()
        #expect(model.stage == .ready)
        session.switchAccount()
        #expect(model.stage == .loading, "Sin volver a cargar, lo de la otra cuenta no se ve")
        #expect(model.profile == nil)
        #expect(model.source == nil)
    }

    @Test func aCancelledLoadIsNotAnError() async {
        let gated = GatedStaff()
        let model = entry(gated)
        let loading = Task { await model.load() }
        await gated.me.requested()
        loading.cancel()
        await gated.me.fail(CancellationError())
        await loading.value
        #expect(model.stage == .loading)
    }

    @Test func aRejectedRequestSaysWhyTheAPISays() async {
        let repository = FakeStaffRepository(profile: profile([]))
        let model = entry(repository)
        await model.load()
        await repository.setFailure(StaffRejected(message: "Ese evento ya terminó."))
        await model.requestAccess()
        #expect(model.requestProblem == "Ese evento ya terminó.")
    }
}

