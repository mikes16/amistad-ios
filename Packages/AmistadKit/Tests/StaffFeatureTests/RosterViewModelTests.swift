@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// La lista guardada del evento, de la cuenta con sesión.
private func stored(_ registrations: [RosterRegistration]) -> StoredRoster {
    StoredRoster(
        eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: registrations,
        since: Date(timeIntervalSince1970: 500), syncedAt: december12, ticketKeys: []
    )
}

private let jose = registration("r1", "José Pérez", phone: "4567")
private let ana = registration("r2", "Ana Torres", attendees: [
    RosterAttendee(id: "a1", name: "Ana Torres", isActive: true),
    RosterAttendee(id: "a2", name: "Íñigo Méndez", isActive: false),
], payment: .pending, due: 25000)
private let luis = registration("r3", "Luis Gómez", phone: "1200")

@MainActor
@Suite("Servidores: la lista y buscar")
struct RosterViewModelTests {
    private let session = FakeStaffSession()
    private let store = MemoryRosterStore()
    /// Entrada en todo el evento.
    private let mine = profile([staffEvent(grants: [grant(.checkin)])])

    private func list(
        repository: any StaffRepository = FakeStaffRepository(),
        roster: any RosterRepository = FakeStaffRepository(),
        rosters: OfflineRosters? = nil,
        profile: (@MainActor () -> StaffProfile?)? = nil,
        now: @escaping @Sendable () -> Date = { december12 },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in throw CancellationError() }
    ) -> RosterViewModel {
        let mine = mine
        return RosterViewModel(
            eventId: "ev_1", title: "Obra de Navidad", repository: repository,
            rosters: rosters ?? OfflineRosters(store: store, session: session, repository: roster, now: { december12 }),
            session: session, profile: profile ?? { mine }, now: now, sleep: sleep
        )
    }

    // MARK: - Buscar en la lista guardada

    @Test func searchingTheSavedListWithAndWithoutAccentsCaseOrPhone() async {
        await store.save(stored([luis, jose, ana]))
        let model = list()
        #expect(model.rows.isEmpty, "Antes de cargar no hay lista")
        await model.load()
        #expect(model.rows.map(\.id) == ["r2", "r1", "r3"], "Toda la lista, por nombre")
        let found = { (query: String) -> [String] in
            model.query = query
            return model.rows.map(\.id)
        }
        #expect(found("JOSE") == ["r1"])
        #expect(found("pérez josé") == ["r1"])
        #expect(found("inigo") == ["r2"], "También las personas que ya no van")
        #expect(found("4567") == ["r1"])
        #expect(found("(81) 1234-4567") == ["r1"])
        #expect(found("zz") == [])
        #expect(found("  ") == ["r2", "r1", "r3"])
    }

    @Test func whatCannotBeSearchedYetSaysWhy() async {
        await store.save(stored([jose]))
        let model = list()
        await model.load()
        model.query = "j"
        #expect(model.queryProblem == "Escribe al menos 2 letras.")
        #expect(model.rows.isEmpty)
        #expect(!model.canSearchServer)
        model.query = "45"
        #expect(model.queryProblem == "Escribe al menos 4 dígitos del celular.")
        #expect(!model.canSearchServer)
        model.query = "jo"
        #expect(model.queryProblem == nil)
        #expect(model.rows.map(\.id) == ["r1"])
    }

    @Test func eachRowSaysPeoplePaymentAndStatus() {
        #expect(RosterViewModel.row(ana) == .init(
            id: "r2", name: "Ana Torres", people: "1 persona · 1 ya no va", payment: "Falta pagar $250",
            needsAttention: true, status: nil
        ))
        let gone = registration("r9", "", status: .cancelled, attendees: [
            RosterAttendee(id: "x1", name: "", isActive: false), RosterAttendee(id: "x2", name: "", isActive: false),
        ], payment: .refunded)
        #expect(RosterViewModel.row(gone) == .init(
            id: "r9", name: "Sin nombre", people: "0 personas · 2 ya no van", payment: "Reembolsado · puede entrar",
            needsAttention: false, status: "Cancelado"
        ))
    }

    // MARK: - Buscar en el servidor

    @Test func theServerIsOfferedOnlyWhenTheListHasNothing() async {
        let repository = FakeStaffRepository(registrations: [registration("x1", "Marta Ríos", status: .cancelled)])
        await store.save(stored([jose]))
        let model = list(repository: repository)
        await model.load()
        model.query = "jose"
        #expect(!model.canSearchServer, "Lo encontró la lista")
        model.query = "  marta "
        #expect(model.canSearchServer)
        await model.searchServer()
        #expect(await repository.searches == ["marta"])
        #expect(model.serverRows?.map(\.id) == ["x1"])
        #expect(model.serverRows?.first?.status == "Cancelado")
        #expect(model.registration("x1")?.contactName == "Marta Ríos", "Se abre lo que encontró el servidor")
        #expect(!model.canSearchServer, "Ya se le preguntó por esto")
        model.query = "martha"
        #expect(model.serverResults == nil, "Otra búsqueda borra lo de antes")
        #expect(model.canSearchServer)
    }

    @Test func withoutConnectionOnlyTheListIsSearched() async {
        let repository = FakeStaffRepository(failing: true)
        let model = list(repository: repository)
        await model.load()
        model.query = "marta"
        await model.searchServer()
        #expect(model.serverProblem == "Sin conexión: solo se busca en la lista guardada.")
        #expect(model.serverResults == nil)

        await repository.setFailure(AppError(.failed))
        model.query = "martha"
        await model.searchServer()
        #expect(model.serverProblem == "No pudimos buscar en el servidor. Inténtalo de nuevo.")
        model.query = "marth"
        #expect(model.serverProblem == nil)
    }

    @Test func anAnswerForWhatWasWrittenBeforeIsNotShown() async {
        let gated = GatedStaff()
        let model = list(repository: gated)
        await model.load()
        model.query = "marta"
        let searching = Task { await model.searchServer() }
        await gated.search.requested()
        #expect(model.isSearchingServer)
        let again = Task { await model.searchServer() }
        await settle()
        #expect(await gated.calls.count("search") == 1, "Un segundo toque no pide otra")
        model.query = "martina"
        await gated.search.answer([registration("x1", "Marta Ríos")])
        await searching.value
        await again.value
        #expect(model.serverResults == nil)

        let failing = Task { await model.searchServer() }
        await gated.search.requested()
        model.query = "martin"
        await gated.search.fail(AppError(.offline))
        await failing.value
        #expect(model.serverProblem == nil)
    }

    @Test func whatArrivesWithAnotherSessionIsNotShown() async {
        let gated = GatedStaff()
        await store.save(stored([jose]))
        let model = list(repository: gated)
        await model.load()
        #expect(model.roster != nil)
        model.query = "marta"
        let searching = Task { await model.searchServer() }
        await gated.search.requested()
        session.switchAccount()
        #expect(model.roster == nil, "La lista de la otra cuenta no se ve")
        await gated.search.answer([registration("x1", "Marta Ríos")])
        await searching.value
        #expect(model.serverResults == nil)
    }

    // MARK: - Refrescar

    @Test func refreshingDownloadsAndAFailureKeepsTheList() async {
        let roster = FakeStaffRepository()
        let model = list(roster: roster)
        await model.load()
        #expect(model.roster == nil)
        await model.refresh()
        #expect(model.rows.map(\.name) == ["Jorge Treviño", "Laura Méndez"])

        await roster.setFailure(AppError(.offline))
        await model.refresh()
        #expect(model.rows.count == 2, "Sin red se queda lo que había")
    }

    @Test func losingCheckinEmptiesTheList() async {
        let roster = FakeStaffRepository()
        await store.save(stored([jose]))
        await roster.setFailure(AppError(.failed, code: "permission_denied"))
        let model = list(roster: roster)
        await model.load()
        #expect(model.rows.count == 1)
        await model.refresh()
        #expect(model.roster == nil)
        #expect(model.rows.isEmpty)
    }

    @Test func aSecondPullWhileRefreshingDoesNotSyncAgain() async {
        let gated = GatedRoster()
        let model = list(roster: gated)
        let first = Task { await model.refresh() }
        await gated.pages.requested()
        #expect(model.isRefreshing)
        let second = Task { await model.refresh() }
        await settle()
        await gated.pages.answer(page([jose]))
        await first.value
        await second.value
        await settle()
        #expect(await gated.log.requests.count == 1)
        #expect(!model.isRefreshing)
        #expect(model.rows.map(\.id) == ["r1"])
    }

    @Test func aRefreshForAnotherSessionIsNotShown() async {
        let gated = GatedRoster()
        let model = list(roster: gated)
        let refreshing = Task { await model.refresh() }
        await gated.pages.requested()
        session.switchAccount()
        #expect(!model.isRefreshing, "El refresco es de la otra cuenta")
        // Jalar con la cuenta nueva no se pierde: se sincroniza en cuanto termina la de la otra.
        let current = Task { await model.refresh() }
        await settle()
        await gated.pages.answer(page([jose]))
        await gated.pages.requested()
        #expect(model.roster == nil, "Lo de la otra cuenta no se mostró")
        await gated.pages.answer(page([luis]))
        await refreshing.value
        await current.value
        #expect(model.rows.map(\.id) == ["r3"])
    }
}

@MainActor
@Suite("Servidores: la lista se pone al día")
struct RosterFollowsTests {
    private let session = FakeStaffSession()
    private let store = MemoryRosterStore()
    private let mine = profile([staffEvent(grants: [grant(.checkin)])])

    private func stored(_ registrations: [RosterRegistration], scope: String = "event", syncedAt: Date = december12) -> StoredRoster {
        StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: scope, registrations: registrations,
            since: Date(timeIntervalSince1970: 500), syncedAt: syncedAt, ticketKeys: []
        )
    }

    @Test func aListOfAWiderScopeIsNotShownWithMyNarrowerPermission() async {
        // Bajé la lista con Entrada en todo el evento; ahora solo tengo una función y no hay red.
        await _ = store.save(stored([registration("r_1", sessionId: "se_1"), registration("r_2", sessionId: "se_2")], scope: "event"))
        let offline = FakeStaffRepository(failing: true)
        let narrow = profile([staffEvent(grants: [grant(.checkin, sessionId: "se_1")])])
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: offline,
            rosters: OfflineRosters(store: store, session: session, repository: offline, now: { december12 }),
            session: session, profile: { narrow }, now: { december12 }
        )
        await list.load()
        #expect(list.rows.isEmpty)
        await list.refresh()
        #expect(list.rows.isEmpty, "Y jalar sin red tampoco la enseña")
        #expect(list.rosterNotice(at: december12) == .init(text: "Sin conexión y sin lista guardada. Conéctate para descargarla.", isWarning: true))
    }

    @Test func aSyncMadeByAnotherScreenUpdatesTheOpenList() async {
        let repository = FakeStaffRepository(registrations: [registration("r_1")])
        let rosters = OfflineRosters(store: store, session: session, repository: repository, now: { december12 })
        _ = await rosters.sync(eventId: "ev_1", scope: "event", keys: [])
        let mine = mine
        let list = RosterViewModel(eventId: "ev_1", title: "X", repository: repository, rosters: rosters, session: session, profile: { mine }, now: { december12 })
        await list.load()
        #expect(list.rows.map(\.id) == ["r_1"])
        let key = list.reloadKey

        // La pantalla del evento (debajo) sincroniza: llega uno nuevo y se cancela otro.
        await repository.setChanges([registration("r_1", status: .cancelled), registration("r_2", "Beto")], serverTime: Date(timeIntervalSince1970: 2_000))
        _ = await rosters.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(list.reloadKey != key, "La pantalla vuelve a leer")
        await list.load()
        #expect(list.rows.map(\.id) == ["r_2"])
        list.query = "beto"
        #expect(list.rows.map(\.id) == ["r_2"])
        #expect(!list.canSearchServer, "Ya está guardado: no se manda al servidor")
    }

    @Test func theEventAndTheListScreensDoNotDownloadTheWholeListAgainAndAgain() async {
        let repository = FakeStaffRepository(registrations: [registration("r_1")])
        let rosters = OfflineRosters(store: store, session: session, repository: repository, now: { december12 })
        let box = ProfileBox(profile([staffEvent(grants: [grant(.checkin)])]))
        let event = StaffEventViewModel(eventId: "ev_1", repository: repository, rosters: rosters, session: session, profile: { box.value }, now: { december12 })
        let list = RosterViewModel(eventId: "ev_1", title: "X", repository: repository, rosters: rosters, session: session, profile: { box.value }, now: { december12 })
        await event.sync()
        // Cambian mis permisos con las dos abiertas: las dos leen los de ahora.
        box.value = profile([staffEvent(grants: [grant(.checkin, sessionId: "se_1")])], requests: [])
        for _ in 0 ..< 3 {
            await event.sync()
            await list.refresh()
        }
        let full = await repository.rosterRequests.filter { $0.since == nil }.count
        #expect(full == 2, "Una al principio y una por los permisos nuevos")
        #expect(await store.load(eventId: "ev_1")?.ticketKeys == box.value?.ticketKeys, "Las llaves de mis permisos de ahora")
    }

    @Test func theListSaysHowOldItIsAndWarnsWhenStale() async {
        await _ = store.save(stored([registration("r_1")], syncedAt: december12.addingTimeInterval(-12 * 60)))
        let offline = FakeStaffRepository(failing: true)
        let mine = mine
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: offline,
            rosters: OfflineRosters(store: store, session: session, repository: offline, now: { december12 }),
            session: session, profile: { mine }, now: { december12 }
        )
        await list.load()
        #expect(list.rosterAge(at: december12) == "Lista de hace 12 min")
        #expect(list.rosterNotice(at: december12) == nil)
        #expect(list.rosterNotice(at: december12.addingTimeInterval(3_600)) == .init(
            text: "La lista tiene más de una hora: puede faltar quien se registró o pagó después.", isWarning: true
        ))
        await list.refresh()
        #expect(list.rosterNotice(at: december12) == .init(text: "Sin conexión: usas la lista guardada.", isWarning: true))
        #expect(list.rows.count == 1)
    }

    @Test func whileVisibleItSyncsEveryTwoMinutes() async {
        let ticks = Gate<Void>()
        let repository = FakeStaffRepository()
        let mine = mine
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: repository,
            rosters: OfflineRosters(store: store, session: session, repository: repository, now: { december12 }),
            session: session, profile: { mine }, now: { december12 }, sleep: { _ in try await ticks.wait() }
        )
        let keeping = Task { await list.keepSynced() }
        await ticks.requested()
        #expect(await repository.rosterRequests.isEmpty)
        await ticks.answer(())
        await ticks.requested()
        #expect(await repository.rosterRequests.count == 1)
        #expect(list.rows.count == 2)
        keeping.cancel()
        await ticks.fail(CancellationError())
        await keeping.value
    }

    @Test func refreshingWithoutChangesDoesNotRebuildTheIndex() async {
        let repository = FakeStaffRepository(registrations: [registration("r_1")])
        let clock = Clock(december12)
        let mine = mine
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: repository,
            rosters: OfflineRosters(store: store, session: session, repository: repository, now: { clock.now }),
            session: session, profile: { mine }, now: { clock.now }
        )
        await list.refresh()
        #expect(list.indexRevision == 1)
        clock.now = december12.addingTimeInterval(120)
        await list.refresh()
        #expect(list.roster?.syncedAt == december12.addingTimeInterval(120), "La lista es la nueva (otra hora)")
        #expect(list.indexRevision == 1, "Mismos registros: el índice no se vuelve a armar")
        await repository.setChanges([registration("r_2")], serverTime: Date(timeIntervalSince1970: 3_000))
        await list.refresh()
        #expect(list.indexRevision == 2)
    }

    @Test func aCheckinThatExpiresWithTheListOpenHidesIt() async {
        await _ = store.save(stored([registration("r_1")]))
        let clock = Clock(december12)
        let expiring = profile([staffEvent(grants: [grant(.checkin, expiresAt: december12.addingTimeInterval(60))])])
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: FakeStaffRepository(),
            rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository(), now: { december12 }),
            session: session, profile: { expiring }, now: { clock.now }
        )
        await list.load()
        #expect(list.rows.count == 1)
        clock.now = december12.addingTimeInterval(61)
        #expect(list.rows.isEmpty, "En ese momento, sin volver a cargar")
        #expect(list.roster == nil)
        list.query = "zz"
        #expect(!list.canSearchServer)
    }

    /// La del revisor (segunda ronda): la lista sigue mi huella, se entera de otras sincronizaciones y las dos
    /// pantallas no se provocan bajadas completas.
    @Test func theListFollowsMyScopeTheSyncsAndDoesNotPingPong() async {
        let clock = Clock(december12)
        let box = ProfileBox(profile([staffEvent(grants: [grant(.checkin)])]))
        let repository = FakeStaffRepository(registrations: [registration("r_1", sessionId: "se_1"), registration("r_2", sessionId: "se_2")])
        let rosters = OfflineRosters(store: store, session: session, repository: repository)
        let list = RosterViewModel(eventId: "ev_1", title: "X", repository: repository, rosters: rosters, session: session, profile: { box.value }, now: { clock.now })
        await list.refresh()
        #expect(list.rows.count == 2)
        let before = list.reloadKey

        await repository.setChanges([registration("r_1", status: .cancelled), registration("r_3", "Beto")], serverTime: Date(timeIntervalSince1970: 2_000))
        _ = await rosters.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(list.reloadKey != before)
        await list.load()
        #expect(list.rows.map(\.id).sorted() == ["r_2", "r_3"])

        // Ahora solo tengo una función y no hay red: la lista de todo el evento no se ve, ni en memoria.
        box.value = profile([staffEvent(grants: [grant(.checkin, sessionId: "se_1")])])
        await repository.setFailure(AppError(.offline))
        #expect(list.rows.isEmpty, "En el momento")
        await list.load()
        await list.refresh()
        #expect(list.rows.isEmpty)

        // Con red, las dos pantallas piden con la misma huella: una sola bajada completa más.
        await repository.setFailure(nil)
        let asked = await repository.rosterRequests.filter { $0.since == nil }.count
        for _ in 0 ..< 3 {
            _ = await rosters.sync(eventId: "ev_1", scope: "session:se_1", keys: [])
            await list.refresh()
        }
        #expect(await repository.rosterRequests.filter { $0.since == nil }.count == asked + 1)
    }

    @Test func withoutCheckinNothingIsShownNorSearched() async {
        await _ = store.save(stored([registration("r_1")]))
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: FakeStaffRepository(),
            rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository(), now: { december12 }),
            session: session, profile: { profile([staffEvent(grants: [grant(.totals)])]) }, now: { december12 }
        )
        await list.load()
        #expect(list.rows.isEmpty)
        list.query = "zz"
        #expect(!list.canSearchServer)
        #expect(list.rosterNotice(at: december12)?.text == "No tienes el permiso de Entrada vigente en este evento.")
    }

    @Test func whatTheAPISaysWhenItRejectsTheSearchIsShown() async throws {
        let api = RecordingAPI(responding: try real("StaffSearch.muy-corta"))
        let mine = mine
        let list = RosterViewModel(
            eventId: "ev_1", title: "X", repository: StaffFeature.liveRepository(api: api.client),
            rosters: OfflineRosters(store: store, session: session, repository: FakeStaffRepository(), now: { december12 }),
            session: session, profile: { mine }, now: { december12 }
        )
        list.query = "zz"
        await list.searchServer()
        #expect(list.serverProblem == "Escribe al menos 2 letras.")
    }
}

@MainActor
@Suite("Servidores: un registro")
struct RosterEntryTests {
    private let six = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 18, minute: 5)) ?? december12

    private var family: RosterRegistration {
        RosterRegistration(
            id: "r1", status: .cancelled, sessionId: "se_1", contactName: "", phoneLast4: "4567",
            paymentState: .refunded, amountDueCents: 0,
            attendees: [
                RosterAttendee(id: "a1", name: "Jorge Treviño", isActive: true),
                RosterAttendee(id: "a2", name: "", isActive: false),
            ],
            tickets: [
                RosterTicket(id: "t1", kind: .pass, status: .active, codeHash: "h1", attendeeId: "a1"),
                RosterTicket(id: "t2", kind: .pass, status: .void, codeHash: "h2", attendeeId: "a2"),
                RosterTicket(id: "t3", kind: .ticket, status: .void, codeHash: "h3", attendeeId: nil),
            ],
            checkins: [
                RosterCheckin(id: "c1", attendeeId: "a1", sessionId: "se_1", dayId: nil, point: "Puerta 1", scannedAt: six, scannedBy: "Daniel Ramírez"),
            ],
            credentials: [RosterCredential(attendeeId: "a1", kind: .badge, deliveredAt: six)]
        )
    }

    @Test func everythingAboutARegistrationToSee() {
        let sessions = [StaffSession(id: "se_1", title: LocalizedText(es: "Auditorio A"), startsAt: six.addingTimeInterval(-5 * 60), endsAt: nil, dayId: nil, cancelled: false)]
        let model = RosterEntryViewModel(registration: family, sessions: sessions)
        #expect(model.title == "Sin nombre")
        #expect(model.status == "Cancelado")
        #expect(model.payment == "Reembolsado · puede entrar")
        #expect(!model.paymentNeedsAttention)
        #expect(model.session == "Función del sábado 12 de diciembre, 6:00 p.m. · Auditorio A")
        #expect(model.phone == "Celular que termina en 4567")
        #expect(model.people == [
            .init(
                id: "a1", name: "Jorge Treviño", isActive: true, pass: "Pase activo",
                checkins: ["Entró el sábado 12 de diciembre, 6:05 p.m. · Puerta 1 · Daniel Ramírez"],
                credentials: ["Gafete entregado"]
            ),
            .init(id: "a2", name: "Sin nombre", isActive: false, pass: "Pase anulado", checkins: [], credentials: []),
        ])
        #expect(model.registrationTickets == ["Boleto anulado"])
    }

    @Test func withoutTheFunctionsOrForTheWholeEvent() {
        #expect(RosterEntryViewModel(registration: family).session == "Una función del evento")
        let whole = registration("r2", "Ana Torres", payment: .pending, due: 25000)
        let model = RosterEntryViewModel(registration: whole)
        #expect(model.session == "Todo el evento")
        #expect(model.phone == nil)
        #expect(model.status == nil)
        #expect(model.paymentNeedsAttention)
        #expect(model.people.first?.pass == nil, "El boleto es del registro, no de la persona")
        #expect(model.registrationTickets == ["Boleto activo"])
        let bare = RosterCheckin(id: "c", attendeeId: "a", sessionId: nil, dayId: nil, point: "", scannedAt: six, scannedBy: "")
        #expect(RosterEntryViewModel.checkin(bare) == "Entró el sábado 12 de diciembre, 6:05 p.m.")
    }
}
