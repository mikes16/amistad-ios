import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Mi cuenta fija, para el correo.
private actor FixedAccount: StaffAccountRepository {
    private let me: Me?
    init(email: String?) {
        me = email.map { Me(personId: "p_1", name: "Daniel", email: $0, phone: nil, language: .es, hasStaffAccess: true, hasPanelAccess: false) }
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
        #expect(model.profile == .sample)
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

    @Test func anExpiredPermissionIsNoAccess() async {
        let expired = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(-60))])
        let model = entry(FakeStaffRepository(profile: profile([expired])))
        await model.load()
        #expect(model.stage == .noAccess)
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
