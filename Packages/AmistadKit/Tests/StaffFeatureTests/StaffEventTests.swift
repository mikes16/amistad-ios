@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Una hora del 12 de diciembre en la iglesia.
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 12) -> Date {
    ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? december12
}

/// Un evento como lo da `staffAssignments` en un día.
private func assignment(
    _ id: String = "ev_1",
    cancelled: Bool = false,
    mode: CheckinMode = .perSession,
    reentry: Bool = false,
    credentials: [CredentialKind] = [],
    days: [StaffDay] = [],
    sessions: [StaffSession] = []
) -> StaffAssignment {
    StaffAssignment(
        id: id, title: LocalizedText(es: "Obra de Navidad"), startsOn: CalendarDay(december12), endsOn: CalendarDay(december12),
        cancelled: cancelled, ticketing: .perPerson, checkinMode: mode, reentryAllowed: reentry, credentials: credentials,
        points: [], grants: [], days: days, sessions: sessions
    )
}

private func function(_ id: String, at date: Date, title: String? = nil) -> StaffSession {
    StaffSession(id: id, title: title.map { LocalizedText(es: $0) }, startsAt: date, endsAt: nil, dayId: nil, cancelled: false)
}

/// Una lista guardada del evento, de la cuenta con sesión.
private func saved(_ registrations: [RosterRegistration], scope: String = "event", syncedAt: Date) -> StoredRoster {
    StoredRoster(
        eventId: "ev_1", owner: "cuenta-1", scope: scope, registrations: registrations,
        since: Date(timeIntervalSince1970: 500), syncedAt: syncedAt, ticketKeys: []
    )
}

/// Cuánto se pidió esperar.
private actor Waits {
    private(set) var all: [Duration] = []
    func add(_ duration: Duration) { all.append(duration) }
}

@MainActor
@Suite("Servidores: un evento")
struct StaffEventTests {
    private let session = FakeStaffSession()
    private let store = MemoryRosterStore()

    private func screen(
        _ events: [StaffEvent],
        requests: [StaffAccessRequest] = [],
        repository: any StaffRepository = FakeStaffRepository(),
        roster: (any RosterRepository)? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in throw CancellationError() }
    ) -> StaffEventViewModel {
        let mine = profile(events, requests: requests)
        let rosters = OfflineRosters(
            store: store, session: session, repository: roster ?? FakeStaffRepository(profile: mine), now: { december12 }
        )
        return StaffEventViewModel(
            eventId: "ev_1", repository: repository, rosters: rosters, session: session,
            profile: { mine }, now: { december12 }, sleep: sleep
        )
    }

    // MARK: - El cobro sin confirmar

    @Test func anUnconfirmedChargeOfMyAccountIsShownAndReviewedEvenWithoutBoxOffice() async throws {
        // Ya no tengo Taquilla (solo Entrada), y quedó una venta sin confirmar de mi cuenta en este evento.
        let charge = PendingCharge(
            owner: "cuenta-1", eventId: "ev_1", key: KeyMaker.key(5),
            content: .sale(
                BoxOfficeRequest(eventId: "ev_1", sessionId: nil, people: [WalkIn(name: "Karla Ibarra")]), expectedTotalCents: 35000,
                payment: DoorPaymentInput(method: .cash, reference: nil)
            ),
            sentAt: december12.addingTimeInterval(-600), attempts: 1
        )
        let chargeStore = MemoryPendingChargeStore([charge])
        let gated = GatedBoxOffice(FakeStaffRepository())
        let charges = PendingCharges(
            store: chargeStore, session: session, repository: gated,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()), now: { december12 }
        )
        let mine = profile([staffEvent(grants: [grant(.checkin)])])
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: FakeStaffRepository(), rosters: OfflineRosters(store: self.store, session: session, repository: FakeStaffRepository()),
            charges: charges, session: session, profile: { mine }, now: { december12 }
        )
        await model.loadPending()
        guard case .unconfirmed(let shown) = model.pending else {
            Issue.record("Se ve en la pantalla del evento")
            return
        }
        #expect(shown.key == KeyMaker.key(5))

        // «Revisar» sin respuesta: se dice.
        let first = Task { await model.reviewPending() }
        await gated.sales.requested()
        await gated.sales.fail(AppError(.offline))
        await first.value
        #expect(model.pendingProblem?.hasPrefix("Tampoco hubo respuesta esta vez") == true)

        // Con respuesta: era una venta y se vendió; se ve lo vendido.
        let second = Task { await model.reviewPending() }
        await gated.sales.requested()
        await gated.sales.answer(soldOutcome("r_k", total: 35000, people: ["Karla Ibarra"]))
        await second.value
        #expect(model.pending == nil)
        #expect(model.resolvedSale?.tickets.count == 1)
        #expect(model.pendingNotice == "La venta que estaba sin confirmar sí quedó registrada. Ya puedes cobrar aquí.")
        let charges2 = await gated.log.charges
        #expect(charges2.map(\.key) == [KeyMaker.key(5), KeyMaker.key(5)], "Con la misma llave")
    }

    @Test func oneThatCannotBeConfirmedIsDiscardedFromTheEvent() async {
        let charge = PendingCharge(
            owner: "cuenta-1", eventId: "ev_1", key: KeyMaker.key(6),
            content: .payment(
                PaymentRequest(eventId: "ev_1", registrationId: "r_2", amountCents: 100, payment: DoorPaymentInput(method: .cash, reference: nil)),
                names: ["Laura Méndez"]
            ),
            sentAt: december12.addingTimeInterval(-7 * 3600)
        )
        let chargeStore = MemoryPendingChargeStore([charge])
        let charges = PendingCharges(
            store: chargeStore, session: session, repository: GatedBoxOffice(FakeStaffRepository()),
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()), now: { december12 }
        )
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: FakeStaffRepository(), rosters: OfflineRosters(store: self.store, session: session, repository: FakeStaffRepository()),
            charges: charges, session: session, profile: { nil }, now: { december12 }
        )
        await model.loadPending()
        guard case .cannotConfirm(let shown?) = model.pending else {
            Issue.record("También sin ningún permiso en el evento")
            return
        }
        #expect(shown.key == charge.key)
        #expect(shown.seenAt == december12, "Al leerlo queda la hora más tarde vista")
        await model.discardPending()
        #expect(model.pending == nil)
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
    }

    // MARK: - Permisos y alcance

    @Test func eachPermissionSaysWhatItReaches() async {
        let event = staffEvent(grants: [
            grant(.totals, id: "g3", sessionId: "se_1"),
            grant(.boxOffice, id: "g2", dayId: "d_1"),
            grant(.checkin, id: "g1", expiresAt: at(23)),
            grant(.unknown, id: "g4"),
            grant(.coordination, id: "g5", expiresAt: december12.addingTimeInterval(-1)),
        ])
        let details = assignment(
            days: [StaffDay(id: "d_1", date: CalendarDay(december12), startTime: "17:00", endTime: nil)],
            sessions: [function("se_1", at: at(18), title: "Auditorio A")]
        )
        let repository = FakeStaffRepository(assignments: [CalendarDay(december12): [details]])
        let model = screen([event], repository: repository)
        #expect(model.title == "Obra de Navidad")
        #expect(model.dates == "Sábado 12 de diciembre")
        // Sin los días y funciones, se dice qué alcanza sin nombrarlos.
        #expect(model.permissionRows == [
            .init(id: "g1", title: "Entrada", scope: "Todo el evento", expiry: "Vence el sábado 12 de diciembre, 11:00 p.m."),
            .init(id: "g2", title: "Taquilla", scope: "Un día del evento", expiry: nil),
            .init(id: "g3", title: "Totales", scope: "Una función del evento", expiry: nil),
        ], "Lo vencido y lo desconocido no se muestran")
        await model.loadDetails()
        #expect(model.permissionRows.map(\.scope) == [
            "Todo el evento",
            "El sábado 12 de diciembre",
            "Función del sábado 12 de diciembre, 6:00 p.m. · Auditorio A",
        ])
        #expect(model.entryRules == "Una entrada por función")
    }

    @Test func theListFollowsMyScopeByDayAndBySession() async {
        var mine = profile([staffEvent(grants: [grant(.checkin, sessionId: "se_1"), grant(.checkin, dayId: "d_1")])])
        let repository = FakeStaffRepository(profile: mine)
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: repository,
            rosters: OfflineRosters(store: store, session: session, repository: repository, now: { december12 }),
            session: session, profile: { mine }, now: { december12 }
        )
        await model.open()
        #expect(model.roster?.scope == "day:d_1,session:se_1")
        await model.sync()
        #expect(await repository.rosterRequests.map { $0.since == nil } == [true, false], "Después, solo lo que cambió")

        // Me quitaron el día: la lista guardada ya no es la que me toca y se baja completa.
        mine = profile([staffEvent(grants: [grant(.checkin, sessionId: "se_1")])])
        await model.sync()
        #expect(model.roster?.scope == "session:se_1")
        #expect(await repository.rosterRequests.last?.since == nil)
    }

    @Test func eachSectionOnlyWithItsPermissionAndItsScope() async {
        let onlyCheckin = screen([staffEvent(grants: [grant(.checkin)])])
        #expect(!onlyCheckin.canSell)
        #expect(!onlyCheckin.canSeeTotals)
        #expect(!onlyCheckin.canCoordinate)
        #expect(onlyCheckin.scope(of: .boxOffice) == nil)

        let all = screen([staffEvent(grants: [
            grant(.boxOffice, sessionId: "se_6"), grant(.boxOffice, sessionId: "se_8"), grant(.totals), grant(.coordination, dayId: "d_12"),
        ])])
        #expect(all.canSell)
        #expect(all.canSeeTotals)
        #expect(all.canCoordinate)
        #expect(all.scope(of: .totals) == "Todo el evento")
        #expect(all.scope(of: .boxOffice) == "Una función del evento", "Sin los nombres todavía")
        #expect(all.scope(of: .coordination) == "Un día del evento")

        // Uno que vence a medio uso deja de mostrarse en ese momento.
        let expiring = screen([staffEvent(grants: [grant(.checkin), grant(.totals, expiresAt: december12.addingTimeInterval(-1))])])
        #expect(!expiring.canSeeTotals)
    }

    @Test func theDetailsComeFromEachDayOfTheEvent() async {
        let event = staffEvent(grants: [grant(.checkin)], startsOn: CalendarDay(year: 2026, month: 12, day: 11), endsOn: CalendarDay(year: 2026, month: 12, day: 13))
        let first = function("se_a", at: at(18, day: 11))
        let repository = FakeStaffRepository(assignments: [
            CalendarDay(year: 2026, month: 12, day: 11): [assignment(
                mode: .perDay, reentry: true, credentials: [.badge, .wristband],
                days: [StaffDay(id: "d_11", date: CalendarDay(year: 2026, month: 12, day: 11), startTime: nil, endTime: nil)],
                sessions: [first]
            )],
            CalendarDay(year: 2026, month: 12, day: 12): [assignment("ev_other")],
            CalendarDay(year: 2026, month: 12, day: 13): [assignment(
                cancelled: true, mode: .perDay, reentry: true, credentials: [.badge, .wristband],
                days: [StaffDay(id: "d_13", date: CalendarDay(year: 2026, month: 12, day: 13), startTime: nil, endTime: nil)],
                sessions: [first, function("se_b", at: at(18, day: 13))]
            )],
        ])
        let model = screen([event], repository: repository)
        #expect(model.entryRules == nil)
        await model.loadDetails()
        // Desde ayer (hoy es el 12): el que empezó antes ya no se pide.
        #expect(await repository.assignmentRequests == [11, 12, 13].map { CalendarDay(year: 2026, month: 12, day: $0) })
        #expect(model.details?.days.map(\.id) == ["d_11", "d_13"])
        #expect(model.details?.sessions.map(\.id) == ["se_a", "se_b"])
        #expect(model.isCancelled)
        #expect(model.entryRules == "Una entrada por día · Se permite reingreso · Se entrega: gafete, pulsera")
    }

    @Test func aLongEventAsksForTwoWeeksFromYesterdayAtMostAndAFailureLeavesNoDetails() async {
        let long = staffEvent(grants: [grant(.checkin)], startsOn: CalendarDay(year: 2026, month: 11, day: 1), endsOn: CalendarDay(year: 2027, month: 1, day: 31))
        let repository = FakeStaffRepository()
        await screen([long], repository: repository).loadDetails()
        let asked = await repository.assignmentRequests
        #expect(asked.count == 14)
        #expect(asked.first == CalendarDay(year: 2026, month: 12, day: 11), "Desde ayer, no desde que empezó")
        #expect(asked.last == CalendarDay(year: 2026, month: 12, day: 24), "Hasta hoy + 12")

        let failing = screen([staffEvent(grants: [grant(.checkin)])], repository: FakeStaffRepository(failing: true))
        await failing.loadDetails()
        #expect(failing.details == nil)
        #expect(failing.permissionRows.map(\.scope) == ["Todo el evento"])
    }

    @Test func theDaysWhoseRulesAreAsked() {
        func day(_ month: Int, _ day: Int, _ year: Int = 2026) -> CalendarDay { CalendarDay(year: year, month: month, day: day) }
        // Cruza de año.
        #expect(DoorRules.window(startsOn: day(12, 30), endsOn: day(1, 2, 2027), today: day(12, 1)) == [day(12, 30), day(12, 31), day(1, 1, 2027), day(1, 2, 2027)])
        // Un curso de 31 días, el día 21: desde ayer hasta el final.
        #expect(DoorRules.window(startsOn: day(11, 18), endsOn: day(12, 18), today: day(12, 8)) == (7 ... 18).map { day(12, $0) })
        // Dos semanas como mucho: de ayer a hoy + 12.
        #expect(DoorRules.window(startsOn: day(11, 1), endsOn: day(3, 1, 2027), today: day(12, 20)) == (19 ... 31).map { day(12, $0) } + [day(1, 1, 2027)])
        // El primer día no pide el de antes; ayer cruza de año.
        #expect(DoorRules.window(startsOn: day(12, 12), endsOn: day(12, 13), today: day(12, 12)) == [day(12, 12), day(12, 13)])
        #expect(DoorRules.window(startsOn: day(12, 30), endsOn: day(1, 2, 2027), today: day(1, 1, 2027)) == [day(12, 31), day(1, 1, 2027), day(1, 2, 2027)])
        // El día siguiente al último: ese último (ayer).
        #expect(DoorRules.window(startsOn: day(12, 12), endsOn: day(12, 13), today: day(12, 14)) == [day(12, 12), day(12, 13)])
        // Antes de empezar, sus primeros días; ya terminado, los últimos.
        #expect(DoorRules.window(startsOn: day(12, 20), endsOn: day(12, 21), today: day(12, 1)) == [day(12, 20), day(12, 21)])
        #expect(DoorRules.window(startsOn: day(11, 1), endsOn: day(11, 30), today: day(12, 8)) == (17 ... 30).map { day(11, $0) })
    }

    // MARK: - Sin Entrada

    @Test func withoutCheckinThereIsNoListButICanAskForIt() async {
        let repository = FakeStaffRepository()
        let roster = FakeStaffRepository()
        let model = screen([staffEvent(grants: [grant(.boxOffice)])], repository: repository, roster: roster)
        await store.save(saved([registration("r1")], syncedAt: december12))
        #expect(!model.hasNoPermissions)
        #expect(!model.canCheckIn)
        await model.open()
        #expect(await roster.rosterRequests.isEmpty)
        #expect(model.roster == nil)
        #expect(model.rosterNotice(at: december12) == nil)

        await model.requestCheckin()
        #expect(await repository.accessRequests.map { "\($0.eventId ?? "") \($0.permission?.rawValue ?? "")" } == ["ev_1 checkin"])
        #expect(model.hasPendingCheckinRequest)
        await model.requestCheckin()
        #expect(await repository.accessRequests.count == 1, "No se pide dos veces")
    }

    @Test func aPendingCheckinRequestFromBeforeIsNotAskedAgain() async {
        let pending = { (eventId: String) in
            StaffAccessRequest(id: "rq", eventId: eventId, eventTitle: nil, permission: .checkin, status: .pending, createdAt: december12, decidedAt: nil)
        }
        let repository = FakeStaffRepository()
        let model = screen([staffEvent(grants: [grant(.boxOffice)])], requests: [pending("ev_1")], repository: repository)
        #expect(model.hasPendingCheckinRequest)
        await model.requestCheckin()
        #expect(await repository.accessRequests.isEmpty)

        let elsewhere = screen([staffEvent(grants: [grant(.boxOffice)])], requests: [pending("ev_other")], repository: repository)
        #expect(!elsewhere.hasPendingCheckinRequest)
        await elsewhere.requestCheckin()
        #expect(await repository.accessRequests.count == 1)
    }

    @Test func aFailedCheckinRequestSaysWhy() async {
        let model = screen([staffEvent(grants: [grant(.boxOffice)])], repository: FakeStaffRepository(failing: true))
        await model.requestCheckin()
        #expect(model.requestProblem == AppError(.offline).message)
        #expect(!model.hasPendingCheckinRequest)
    }

    @Test func anEventWhereIHaveNothing() async {
        let roster = FakeStaffRepository()
        let model = screen([staffEvent("ev_other", grants: [grant(.checkin)])], roster: roster)
        #expect(model.hasNoPermissions)
        #expect(model.title == "Evento")
        #expect(model.dates == nil)
        #expect(model.permissionRows.isEmpty)
        await model.open()
        #expect(await roster.rosterRequests.isEmpty)
    }

    // MARK: - La lista

    @Test func openingShowsTheSavedListAtOnceAndThenUpdatesIt() async {
        let gated = GatedRoster()
        let stored = saved([registration("r1")], syncedAt: december12.addingTimeInterval(-30 * 60))
        await store.save(stored)
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: gated)
        let opening = Task { await model.open() }
        await gated.pages.requested()
        #expect(model.roster == stored, "Lo guardado se ve de inmediato")
        #expect(model.isSyncing)
        #expect(model.rosterAge(at: december12) == "Lista de hace 30 min")
        #expect(model.rosterSummary == "1 registro · 1 persona")
        #expect(model.rosterNotice(at: december12) == nil)
        await gated.pages.answer(page([registration("r2", "Luis Gómez")]))
        await opening.value
        #expect(await gated.log.requests.map(\.since) == [stored.since])
        #expect(model.roster?.registrations.map(\.id) == ["r1", "r2"])
        #expect(model.syncStatus == .synced)
        #expect(!model.isSyncing)
        #expect(model.rosterAge(at: december12) == "Lista de hace un momento")
    }

    @Test func theFirstDownloadSaysHowFarItGoes() async {
        let gated = GatedRoster()
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: gated)
        let opening = Task { await model.open() }
        await gated.pages.requested()
        #expect(model.rosterNotice(at: december12) == .init(text: "Descargando la lista…", isWarning: false))
        await gated.pages.answer(page([registration("r1")], next: "c1"))
        await gated.pages.requested()
        #expect(model.rosterNotice(at: december12) == .init(text: "Descargando la lista… 1 registro.", isWarning: false))
        #expect(model.roster == nil, "A medias no se muestra")
        await gated.pages.answer(page([registration("r2", "Luis Gómez")]))
        await opening.value
        #expect(model.rosterNotice(at: december12) == nil)
        #expect(model.rosterSummary == "2 registros · 2 personas")
    }

    @Test func withTheTotalOfTheAPIItSaysHowMuchIsLeft() async {
        let gated = GatedRoster()
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: gated)
        let opening = Task { await model.open() }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r1")], next: "c1", total: 250))
        await gated.pages.requested()
        #expect(model.rosterNotice(at: december12) == .init(text: "Descargando la lista… 1 de 250 registros.", isWarning: false))
        await gated.pages.answer(page([registration("r2", "Luis Gómez")], total: 250))
        await opening.value
        #expect(model.rosterNotice(at: december12) == nil)
    }

    @Test func withoutConnectionTheSavedListIsUsedAndItsAgeIsSaid() async {
        let repository = FakeStaffRepository(failing: true)
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: repository)
        await model.open()
        #expect(model.rosterNotice(at: december12) == .init(text: "Sin conexión y sin lista guardada. Conéctate para descargarla.", isWarning: true))

        await store.save(saved([registration("r1")], syncedAt: december12.addingTimeInterval(-12 * 60)))
        let withList = screen([staffEvent(grants: [grant(.checkin)])], roster: repository)
        await withList.open()
        #expect(withList.roster != nil)
        #expect(withList.syncStatus == .offline)
        #expect(withList.rosterAge(at: december12) == "Lista de hace 12 min")
        #expect(withList.rosterNotice(at: december12) == .init(text: "Sin conexión: usas la lista guardada.", isWarning: true))
        #expect(withList.rosterNotice(at: december12.addingTimeInterval(60 * 60)) == .init(
            text: "Sin conexión. La lista tiene más de una hora: puede faltar quien se registró o pagó después.", isWarning: true
        ))
    }

    @Test func aFailureKeepsTheSavedListAndSaysSo() async {
        let repository = FakeStaffRepository()
        await repository.setFailure(AppError(.failed))
        await store.save(saved([registration("r1")], syncedAt: december12))
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: repository)
        await model.open()
        #expect(model.roster != nil)
        #expect(model.rosterNotice(at: december12) == .init(
            text: "No pudimos actualizar la lista. Inténtalo de nuevo. Usas la lista guardada.", isWarning: true
        ))
    }

    @Test func losingCheckinRemovesTheSavedList() async {
        let repository = FakeStaffRepository()
        await repository.setFailure(AppError(.failed, code: "permission_denied"))
        await store.save(saved([registration("r1")], syncedAt: december12))
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: repository)
        await model.open()
        #expect(model.roster == nil)
        #expect(await store.eventIds().isEmpty)
        #expect(model.rosterNotice(at: december12) == .init(
            text: "Ya no tienes el permiso de Entrada en este evento. La lista guardada se borró.", isWarning: true
        ))
    }

    @Test func anOldListIsAWarningEvenAfterSyncing() async {
        let model = screen([staffEvent(grants: [grant(.checkin)])])
        await model.open()
        #expect(model.syncStatus == .synced)
        #expect(model.rosterNotice(at: december12.addingTimeInterval(59 * 60)) == nil)
        #expect(model.rosterNotice(at: december12.addingTimeInterval(61 * 60)) == .init(
            text: "La lista tiene más de una hora: puede faltar quien se registró o pagó después.", isWarning: true
        ))
    }

    @Test func whileVisibleItSyncsEveryTwoMinutesUntilItLeaves() async {
        let ticks = Gate<Void>()
        let waits = Waits()
        let roster = FakeStaffRepository()
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: roster) { duration in
            await waits.add(duration)
            try await ticks.wait()
        }
        let keeping = Task { await model.keepSynced() }
        await ticks.requested()
        #expect(await roster.rosterRequests.isEmpty, "Espera antes de la primera")
        await ticks.answer(())
        await ticks.requested()
        #expect(await roster.rosterRequests.count == 1)
        await ticks.answer(())
        await ticks.requested()
        #expect(await roster.rosterRequests.count == 2)
        keeping.cancel()
        await ticks.fail(CancellationError())
        await keeping.value
        #expect(await waits.all == [.seconds(120), .seconds(120), .seconds(120)])
        #expect(await roster.rosterRequests.count == 2, "Al irse ya no sincroniza")
    }

    // MARK: - Otra sesión

    @Test func aListThatArrivesWithAnotherSessionIsNotShown() async {
        let gated = GatedRoster()
        let model = screen([staffEvent(grants: [grant(.checkin)])], roster: gated)
        let opening = Task { await model.open() }
        await gated.pages.requested()
        session.switchAccount()
        await gated.pages.answer(page([registration("r1")]))
        await opening.value
        #expect(model.roster == nil)
        #expect(model.syncStatus == nil)
        #expect(await store.eventIds().isEmpty)
    }

    @Test func detailsAndRequestsThatArriveWithAnotherSessionAreNotShown() async {
        let gated = GatedStaff()
        let model = screen([staffEvent(grants: [grant(.boxOffice)])], repository: gated)
        let loading = Task { await model.loadDetails() }
        await gated.assignments.requested()
        session.switchAccount()
        await gated.assignments.answer([assignment(cancelled: true)])
        await loading.value
        #expect(model.details == nil)
        #expect(!model.isCancelled)

        let asking = Task { await model.requestCheckin() }
        await gated.request.requested()
        #expect(model.isRequesting)
        session.switchAccount()
        await gated.request.answer(StaffAccessRequest(id: "rq", eventId: "ev_1", eventTitle: nil, permission: .checkin, status: .pending, createdAt: december12, decidedAt: nil))
        await asking.value
        #expect(!model.requestedCheckin)
    }

    // MARK: - Revisión del PR #10

    @Test func newPermissionsReloadTheScreen() async {
        // La notificación «te dieron Entrada» abrió el evento antes de que llegaran mis permisos nuevos.
        let box = ProfileBox(profile([staffEvent("ev_other", grants: [grant(.totals)])]))
        let day = StaffDay(id: "d_1", date: CalendarDay(december12), startTime: "18:00", endTime: nil)
        let repository = FakeStaffRepository(
            assignments: [CalendarDay(december12): [assignment(cancelled: true, mode: .perDay, days: [day])]],
            registrations: [registration("r_1")]
        )
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: repository,
            rosters: OfflineRosters(store: store, session: session, repository: repository, now: { december12 }),
            session: session, profile: { box.value }, now: { december12 }
        )
        await model.loadDetails()
        await model.open()
        #expect(model.hasNoPermissions)
        let before = model.permissionKey

        box.value = profile([staffEvent(grants: [grant(.checkin, dayId: "d_1")])])
        #expect(model.permissionKey != before, "La pantalla vuelve a cargar")
        // Lo que corre la pantalla con la huella nueva.
        await model.loadDetails()
        await model.open()
        #expect(model.roster?.registrations.map(\.id) == ["r_1"])
        #expect(model.isCancelled)
        #expect(model.permissionRows.first?.scope == "El sábado 12 de diciembre")
    }

    @Test func anEndedEventDoesNotOfferToAskForCheckin() async {
        let repository = FakeStaffRepository()
        let ended = staffEvent(grants: [grant(.totals)], startsOn: CalendarDay(year: 2026, month: 12, day: 1))
        let model = screen([ended], repository: repository)
        #expect(model.hasEnded)
        #expect(!model.canRequestCheckin)
        await model.requestCheckin()
        #expect(await repository.accessRequests.isEmpty)
        #expect(!screen([staffEvent(grants: [grant(.totals)])]).hasEnded)
        #expect(screen([staffEvent(grants: [grant(.totals)])]).canRequestCheckin)
    }

    @Test func whatTheAPISaysWhenItRejectsTheRequestIsShown() async throws {
        // Lo que contesta la API a un evento terminado o en borrador (`staff.service.ts`).
        let json = #"{"errors":[{"path":["staffRequestAccess"],"message":"Revisa los datos marcados.","extensions":{"fields":[{"field":"input.eventId","message":"Ese evento ya terminó."}],"code":"validation_failed","requestId":"x"}}],"data":null}"#
        let api = RecordingAPI(responding: Data(json.utf8))
        let model = screen([staffEvent(grants: [grant(.totals)])], repository: StaffFeature.liveRepository(api: api.client))
        await model.requestCheckin()
        #expect(model.requestProblem == "Ese evento ya terminó.")
    }

    @Test func whatWasLoadedWithAnotherSessionIsNotShown() async {
        let day = StaffDay(id: "d_1", date: CalendarDay(december12), startTime: nil, endTime: nil)
        let repository = FakeStaffRepository(assignments: [CalendarDay(december12): [assignment(days: [day])]])
        let model = screen([staffEvent(grants: [grant(.checkin)])], repository: repository)
        await model.loadDetails()
        await model.open()
        #expect(model.details != nil)
        #expect(model.roster != nil)
        #expect(model.syncStatus == .synced)
        session.switchAccount()
        #expect(model.details == nil)
        #expect(model.roster == nil)
        #expect(model.syncStatus == nil)
    }

    @Test func aCheckinThatExpiresHidesTheListAtThatMoment() async {
        let clock = Clock(december12)
        let event = staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(60))])
        let roster = FakeStaffRepository()
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: FakeStaffRepository(),
            rosters: OfflineRosters(store: store, session: session, repository: roster, now: { december12 }),
            session: session, profile: { profile([event]) }, now: { clock.now }
        )
        await model.open()
        #expect(model.roster != nil)
        clock.now = december12.addingTimeInterval(61)
        #expect(model.roster == nil, "Sin esperar respuesta del servidor")
        #expect(model.rosterSummary == nil)
        #expect(model.rosterNotice(at: clock.now) == nil)
        #expect(await store.eventIds() == ["ev_1"], "El archivo se queda (lo borra la entrada, con sus reglas)")
    }

    @Test func aListUpdatedByAnotherScreenIsReadAgain() async {
        let repository = FakeStaffRepository(registrations: [registration("r_1")])
        let rosters = OfflineRosters(store: store, session: session, repository: repository, now: { december12 })
        let mine = profile([staffEvent(grants: [grant(.checkin)])])
        let model = StaffEventViewModel(
            eventId: "ev_1", repository: repository, rosters: rosters, session: session, profile: { mine }, now: { december12 }
        )
        await model.open()
        let key = model.rosterKey
        await repository.setChanges([registration("r_2", "Beto")], serverTime: Date(timeIntervalSince1970: 2_000))
        _ = await rosters.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(model.rosterKey != key)
        await model.reload()
        #expect(model.rosterSummary == "2 registros · 2 personas")
    }

    @Test func aListThatCouldNotBeSavedSaysSo() async {
        await store.setFailures(save: true)
        let model = screen([staffEvent(grants: [grant(.checkin)])])
        await model.open()
        #expect(model.roster == nil)
        #expect(model.rosterNotice(at: december12) == .init(
            text: "No pudimos guardar la lista en el teléfono. Revisa que haya espacio libre.", isWarning: true
        ))
    }
}

