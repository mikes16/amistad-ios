import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import RegistrationFeature

/// Un boleto de ejemplo con otro estado, de otro evento o con otras entradas.
func ticket(
    _ id: String,
    status: TicketStatus = .active,
    kind: TicketKind = .ticket,
    registrationId: String = "r_1",
    sessionId: String? = nil,
    checkins: [Ticket.Checkin] = [],
    shared: Bool = false,
    holders: [Ticket.Holder] = [Ticket.Holder(attendeeId: "a_1", name: "Ana López", personId: "p_1"), Ticket.Holder(attendeeId: "a_2", name: "Luis Pérez", personId: "p_2")],
    event: RegisteredEvent = MyRegistration.samples[0].event
) -> Ticket {
    Ticket(
        id: id,
        code: "AMS1.k.\(id).s",
        kind: kind,
        status: status,
        holders: holders,
        checkins: checkins,
        registrationId: registrationId,
        sessionId: sessionId,
        sessionStartsAt: sessionId == nil ? nil : Sample.date("2026-12-19T00:00:00Z"),
        shared: shared,
        event: event
    )
}

/// Una entrada como la guarda el servicio (`staff-checkins.service.ts`): por persona; en `single_use` sin función
/// ni día, en `per_session` con la función y en `per_day` con el día.
func checkin(_ attendee: String, _ mode: CheckinMode, at iso: String, session: String? = nil, day: String? = nil) -> Ticket.Checkin {
    Ticket.Checkin(id: "c_\(attendee)_\(iso)", attendeeId: attendee, mode: mode, scannedAt: Sample.date(iso), dayId: day, sessionId: session)
}

/// Un evento cancelado, por venir.
let cancelledEvent = RegisteredEvent(
    id: "ev_cancelled",
    title: LocalizedText(es: "Concierto"),
    startsOn: CalendarDay(year: 2026, month: 12, day: 18),
    endsOn: CalendarDay(year: 2026, month: 12, day: 18),
    cancelled: true
)

/// Un evento que ya terminó (antes de `Sample.now`).
let endedEvent = RegisteredEvent(
    id: "ev_old",
    title: LocalizedText(es: "Noche de alabanza"),
    startsOn: CalendarDay(year: 2026, month: 12, day: 5),
    endsOn: CalendarDay(year: 2026, month: 12, day: 6),
    cancelled: false
)

/// Una cuenta de llamadas.
private actor Calls {
    private(set) var value = 0

    func increment() {
        value += 1
    }
}

/// Mis boletos, pero cada respuesta la suelta la prueba.
private struct HeldTicketsRepository: TicketsRepository, WalletPassRepository {
    let answers = Gate<[Ticket]>()
    let fresh = Gate<Ticket>()
    let shares = Gate<TicketShareLink>()
    let claims = Gate<Ticket>()
    let passes = Gate<Data>()
    /// El boleto de un enlace, si la prueba lo suelta (`holdsShared`).
    let sharedAnswers = Gate<SharedTicket>()
    /// Cuántas veces se pidieron mis boletos.
    let calls = Calls()
    /// Mis boletos sin esperar; `nil`: los suelta la prueba (`answers`).
    var mine: [Ticket]?
    /// El enlace lo suelta la prueba (`sharedAnswers`); si no, contesta el de ejemplo.
    var holdsShared = false

    func tickets(includePast: Bool) async throws -> [Ticket] {
        await calls.increment()
        if let mine { return mine }
        return try await answers.wait()
    }

    func ticket(id: Ticket.ID) async throws -> Ticket { try await fresh.wait() }
    func share(ticketId: Ticket.ID) async throws -> TicketShareLink { try await shares.wait() }
    func sharedTicket(token: String) async throws -> SharedTicket {
        holdsShared ? try await sharedAnswers.wait() : .sample
    }
    func claimSharedTicket(token: String) async throws -> Ticket { try await claims.wait() }
    func applePass(ticketId: Ticket.ID) async throws -> Data { try await passes.wait() }
}

/// Un almacén que se detiene al guardar hasta que la prueba lo suelta.
private actor GatedStore: TicketStore {
    let saves = Gate<Void>()
    private(set) var saved: SavedTickets?
    private(set) var clears = 0

    func load() async -> SavedTickets? { saved }

    func save(_ saved: SavedTickets) async {
        try? await saves.wait()
        self.saved = saved
    }

    func clear() async -> Bool {
        clears += 1
        saved = nil
        return true
    }
}

/// Un almacén que se detiene al leer hasta que la prueba lo suelta.
private actor GatedLoadStore: TicketStore {
    let loads = Gate<Void>()
    let saved: SavedTickets?

    init(saved: SavedTickets?) {
        self.saved = saved
    }

    func load() async -> SavedTickets? {
        try? await loads.wait()
        return saved
    }

    func save(_ saved: SavedTickets) async {}
    func clear() async -> Bool { true }
}

@MainActor
@Suite("Boletos: lo guardado en el teléfono")
struct OfflineTicketsTests {
    private let session = FixedSession(isSignedIn: true)

    @Test func keepsOnlyActiveTicketsOfEventsThatHaveNotEnded() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)

        await offline.save([ticket("t_1"), ticket("t_2", status: .void), ticket("t_3", event: endedEvent)], at: Sample.now, generation: session.generation)

        #expect(await offline.saved()?.tickets.map(\.id) == ["t_1"])
        #expect(await offline.saved()?.savedAt == Sample.now)
    }

    @Test func leavingTheFamilyDropsTheSavedTicketsOfRegistrationsThatStayed() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let mine = [Ticket.Holder(attendeeId: "a_1", name: "Ana López", personId: "p_1")]
        await offline.save([
            ticket("t_shared"),
            ticket("t_mine", registrationId: "r_2", holders: mine),
            ticket("t_link", registrationId: "r_3", shared: true),
        ], at: Sample.now, generation: session.generation)

        // Salí: se fueron conmigo los registros donde solo voy yo; de los demás dejo de ver los boletos.
        await offline.leftFamily(personId: "p_1", generation: session.generation)
        #expect(await offline.saved()?.tickets.map(\.id) == ["t_mine", "t_link"])
    }

    @Test func whatWasAskedWithAnotherSessionIsNotSaved() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let old = session.generation
        session.switchAccount()

        await offline.save([ticket("t_1")], at: Sample.now, generation: old)

        #expect(await store.saved == nil)
        #expect(await offline.saved() == nil)
    }

    @Test func signingOutClearsAndAnotherAccountNeverSeesThem() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation)

        session.isSignedIn = false
        #expect(await offline.saved() == nil, "Sin sesión no se muestra nada")
        session.isSignedIn = true

        // Aunque el aviso de la app no haya llegado, la lectura revisa la sesión y borra.
        #expect(await offline.saved() == nil, "Lo de la cuenta anterior no se muestra")
        #expect(await store.saved == nil, "Se borró del teléfono")
    }

    @Test func switchingAccountsClears() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation)

        session.switchAccount()
        await offline.sessionChanged()

        #expect(await store.saved == nil)
        #expect(await offline.saved() == nil)
    }

    @Test func openingTheSessionAfterLaunchingWithoutItKeepsThem() async {
        // La app arrancó antes del primer desbloqueo: el llavero no se leyó y no hay sesión todavía.
        let signedOut = FixedSession(isSignedIn: false)
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "cuenta-1"))
        let offline = OfflineTickets(store: store, session: signedOut)
        await offline.launched(protectedDataAvailable: false)
        #expect(await store.clears == 0, "Antes del primer desbloqueo no se toca")
        #expect(await offline.saved() == nil, "Pero sin sesión no se muestra")

        // Al volver al frente se abre la misma sesión.
        signedOut.isSignedIn = true
        await offline.sessionChanged()

        #expect(await offline.saved()?.tickets.map(\.id) == ["t_1"])
    }

    @Test func launchingWithoutASessionClears() async {
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "cuenta-1"))
        let offline = OfflineTickets(store: store, session: FixedSession(isSignedIn: false))

        await offline.launched(protectedDataAvailable: true)

        #expect(await store.saved == nil, "La sesión que los guardó ya no está")
    }

    @Test func launchingWithTheSessionKeepsThem() async {
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "cuenta-1"))
        let offline = OfflineTickets(store: store, session: session)

        await offline.launched(protectedDataAvailable: true)

        #expect(await offline.saved()?.tickets.map(\.id) == ["t_1"])
    }

    @Test func aVoidedTicketStopsBeingSaved() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1"), ticket("t_2")], at: Sample.now, generation: session.generation)

        await offline.update(ticket("t_1", status: .void), generation: session.generation)
        await offline.update(ticket("t_2", kind: .pass), generation: session.generation)

        #expect(await store.saved?.tickets.map(\.id) == ["t_2"])
        #expect(await store.saved?.tickets.first?.kind == .pass, "El que sigue activo se reemplaza")
    }

    @Test func aReadThatEndsWithAnotherSessionShowsNothing() async {
        let store = GatedLoadStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "cuenta-1"))
        let offline = OfflineTickets(store: store, session: session)

        let reading = Task { await offline.saved() }
        await store.loads.requested()
        session.switchAccount()
        await store.loads.answer(())

        #expect(await reading.value == nil, "Lo que se leyó para la sesión anterior no se muestra")
    }

    @Test func aSaveThatWasOnItsWayDoesNotOutliveTheSignOut() async {
        let store = GatedStore()
        let offline = OfflineTickets(store: store, session: session)

        let saving = Task { await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation) }
        await store.saves.requested()
        session.isSignedIn = false
        let clearing = Task { await offline.sessionChanged() }
        // El borrado no se adelanta: mientras el guardado espera, no llega al almacén.
        for _ in 0 ..< 200 where await store.clears == 0 {
            await Task.yield()
        }
        #expect(await store.clears == 0)
        await store.saves.answer(())
        await saving.value
        await clearing.value

        #expect(await store.saved == nil, "El borrado espera al guardado que salió antes")
    }

    // MARK: - Al día sin abrir «Mis boletos»

    @Test func refreshingSavesWhatTheAPIGives() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let repository = FakeTicketsRepository(tickets: [ticket("t_1"), ticket("t_2", status: .void)])

        await offline.refresh(from: repository, now: { Sample.now })

        #expect(await store.saved?.tickets.map(\.id) == ["t_1"])
        #expect(await store.saved?.owner == "cuenta-1")
        #expect(await repository.includePastRequests == [false])

        // Sin respuesta, se queda lo que había.
        await repository.setFailure(AppError(.offline))
        await offline.refresh(from: repository, now: { Sample.now })
        #expect(await store.saved?.tickets.map(\.id) == ["t_1"])
    }

    @Test func refreshingWithoutASessionAsksNothing() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1")])
        let store = MemoryTicketStore()
        await OfflineTickets(store: store, session: FixedSession(isSignedIn: false)).refresh(from: repository, now: { Sample.now })
        #expect(await repository.ticketsRequests == 0)
        #expect(await store.saved == nil)
    }

    @Test func aRefreshThatEndsWithAnotherSessionIsNotSaved() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let held = HeldTicketsRepository()

        let refreshing = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        session.switchAccount()
        await held.answers.answer([ticket("t_1")])
        await refreshing.value

        #expect(await store.saved == nil)
    }

    @Test func anOlderRefreshDoesNotOverwriteWhatWasSavedAfter() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let held = HeldTicketsRepository()

        // El refresco sale; mientras, llega un pase guardado de un enlace.
        let refreshing = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        await offline.add(ticket("t_9", shared: true), at: Sample.now, generation: session.generation)
        await held.answers.answer([ticket("t_1")])
        await refreshing.value

        #expect(await store.saved?.tickets.map(\.id) == ["t_9"], "La respuesta vieja no lo quita")
    }

    @Test func aRefreshAskedWhileAnotherGoesRunsOnceMoreAfterIt() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let held = HeldTicketsRepository()

        // A sale con la red lenta; mientras, se confirma un pago y se pide B.
        let first = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        let second = Task { await offline.refresh(from: held, now: { Sample.now }) }
        for _ in 0 ..< 50 { await Task.yield() }
        #expect(await held.calls.value == 1, "Uno a la vez")

        // A contesta la lista de antes del pago; después corre B y trae el boleto nuevo.
        await held.answers.answer([ticket("t_1")])
        await held.answers.requested()
        await held.answers.answer([ticket("t_1"), ticket("t_pagado")])
        await first.value
        await second.value

        #expect(await held.calls.value == 2)
        #expect(await store.saved?.tickets.map(\.id) == ["t_1", "t_pagado"])
    }

    @Test func manyAsksWhileOneGoesAreOneMore() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let held = HeldTicketsRepository()

        let first = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        let others = (0 ..< 3).map { _ in Task { await offline.refresh(from: held, now: { Sample.now }) } }
        for _ in 0 ..< 50 { await Task.yield() }
        await held.answers.answer([ticket("t_1")])
        await held.answers.requested()
        await held.answers.answer([ticket("t_2")])
        // Si saliera otra más, también se contesta: la prueba falla abajo en lugar de quedarse colgada.
        for _ in 0 ..< 50 { await Task.yield() }
        await held.answers.answer([ticket("t_3")])
        await first.value
        for other in others {
            await other.value
        }

        #expect(await held.calls.value == 2, "Una sola petición más")
        #expect(await store.saved?.tickets.map(\.id) == ["t_2"])

        // Y ya sin nada en camino, el siguiente pedido es uno nuevo.
        let next = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        await held.answers.answer([ticket("t_4")])
        await next.value
        #expect(await held.calls.value == 3)
        #expect(await store.saved?.tickets.map(\.id) == ["t_4"])
    }

    @Test func withoutSignalOnTheSecondWhatWasSavedStays() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let held = HeldTicketsRepository()

        let first = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        let second = Task { await offline.refresh(from: held, now: { Sample.now }) }
        for _ in 0 ..< 50 { await Task.yield() }
        await held.answers.answer([ticket("t_1")])
        await held.answers.requested()
        await held.answers.fail(AppError(.offline))
        await first.value
        await second.value

        #expect(await store.saved?.tickets.map(\.id) == ["t_1"])
    }

    @Test func aSessionChangeBetweenThemSavesNothingOfTheOldOne() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        let held = HeldTicketsRepository()

        let first = Task { await offline.refresh(from: held, now: { Sample.now }) }
        await held.answers.requested()
        session.switchAccount()
        let second = Task { await offline.refresh(from: held, now: { Sample.now }) }
        for _ in 0 ..< 50 { await Task.yield() }
        await held.answers.answer([ticket("t_anterior")])
        await held.answers.requested()
        #expect(await store.saved == nil, "La respuesta de la sesión anterior no se guarda")
        await held.answers.answer([ticket("t_nueva")])
        await first.value
        await second.value

        #expect(await store.saved?.tickets.map(\.id) == ["t_nueva"])
        #expect(await store.saved?.owner == session.accountKey)
    }

    @Test func aSavedPassIsAddedToWhatIsSaved() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)

        // Sin nada guardado, empieza lo guardado.
        await offline.add(ticket("t_9", shared: true), at: Sample.now, generation: session.generation)
        #expect(await store.saved?.tickets.map(\.id) == ["t_9"])
        #expect(await store.saved?.owner == "cuenta-1")

        await offline.save([ticket("t_1")], at: Sample.date("2026-12-12T10:00:00Z"), generation: session.generation)
        await offline.add(ticket("t_9", shared: true), at: Sample.now, generation: session.generation)
        #expect(await store.saved?.tickets.map(\.id) == ["t_1", "t_9"])
        #expect(await store.saved?.savedAt == Sample.date("2026-12-12T10:00:00Z"), "Lo demás no se volvió a pedir")

        // Otra vez el mismo: no se repite.
        await offline.add(ticket("t_9", shared: true), at: Sample.now, generation: session.generation)
        #expect(await store.saved?.tickets.map(\.id) == ["t_1", "t_9"])
    }

    @Test func onlyAUsablePassOfThisSessionIsAdded() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.add(ticket("t_void", status: .void), at: Sample.now, generation: session.generation)
        await offline.add(ticket("t_old", event: endedEvent), at: Sample.now, generation: session.generation)
        await offline.add(ticket("t_other"), at: Sample.now, generation: session.generation + 1)
        #expect(await store.saved == nil)

        // Lo de otra cuenta no se toma: se empieza de nuevo.
        let other = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_x")], savedAt: Sample.now, owner: "otra-cuenta"))
        await OfflineTickets(store: other, session: session).add(ticket("t_9"), at: Sample.now, generation: session.generation)
        #expect(await other.saved?.tickets.map(\.id) == ["t_9"])
        #expect(await other.saved?.owner == "cuenta-1")
    }

    // MARK: - De quién es lo guardado

    @Test func whatIsSavedCarriesTheAccountOfTheSessionThatAskedForIt() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation)
        #expect(await store.saved?.owner == "cuenta-1")

        session.switchAccount()
        await offline.save([ticket("t_2")], at: Sample.now, generation: session.generation)
        #expect(await store.saved?.owner == "cuenta-2")
        #expect(await offline.saved()?.tickets.map(\.id) == ["t_2"])
    }

    @Test func whatAnotherAccountSavedIsNotShownAndIsCleared() async {
        // La app se cerró antes de borrar lo de la otra cuenta.
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "otra-cuenta"))
        let offline = OfflineTickets(store: store, session: session)
        await offline.launched(protectedDataAvailable: true)

        #expect(await offline.saved() == nil)
        #expect(await store.saved == nil, "Se borró")
    }

    @Test func beforeTheFirstUnlockWhatAnotherAccountSavedIsNotShownEither() async {
        // Arranca antes del primer desbloqueo, sin sesión todavía, con lo que guardó otra cuenta.
        let signedOut = FixedSession(isSignedIn: false)
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "otra-cuenta"))
        let offline = OfflineTickets(store: store, session: signedOut)
        await offline.launched(protectedDataAvailable: false)
        #expect(await store.clears == 0, "Antes del primer desbloqueo no se toca")

        // Se desbloquea y se abre la sesión de esta cuenta: lo de la otra no se entrega.
        signedOut.isSignedIn = true
        await offline.sessionChanged()

        #expect(await offline.saved() == nil)
        #expect(await store.saved == nil)
    }

    @Test func anUpdateDoesNotTakeWhatAnotherAccountSaved() async {
        let other = SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "otra-cuenta")
        let store = MemoryTicketStore(saved: other)
        let offline = OfflineTickets(store: store, session: session)

        await offline.update(ticket("t_1", kind: .pass), generation: session.generation)

        #expect(await store.saved == other, "No se vuelve de esta cuenta")
    }

    @Test func aClearThatFailsIsTriedAgainWhileThereIsNoSession() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation)
        await store.setClearFails(true)

        session.isSignedIn = false
        await offline.sessionChanged()
        #expect(await store.saved != nil, "El borrado falló")
        #expect(await offline.saved() == nil, "Sin sesión no se muestra")
        #expect(await store.clears == 2, "Y se volvió a intentar")

        await store.setClearFails(false)
        await offline.sessionChanged()
        #expect(await store.saved == nil)
        #expect(await store.clears == 3)

        // Ya se borró: no se vuelve a intentar.
        await offline.sessionChanged()
        #expect(await store.clears == 3)
    }

    @Test func aClearThatFailedNeverReachesAnotherAccount() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation)
        await store.setClearFails(true)

        session.switchAccount()
        await offline.sessionChanged()
        #expect(await store.saved?.owner == "cuenta-1", "El borrado falló")

        #expect(await offline.saved() == nil, "No es de esta cuenta")
        await store.setClearFails(false)
        #expect(await offline.saved() == nil)
        #expect(await store.saved == nil, "Y en cuanto se puede, se borra")
    }

    @Test func theSameAccountComingBackSeesItsOwnIfTheFileSurvived() async {
        let store = MemoryTicketStore()
        let offline = OfflineTickets(store: store, session: session)
        await offline.save([ticket("t_1")], at: Sample.now, generation: session.generation)
        await store.setClearFails(true)
        session.isSignedIn = false
        await offline.sessionChanged()

        // Vuelve a entrar la misma cuenta antes de que se borrara: con sesión decide la llave, y es suyo.
        await store.setClearFails(false)
        session.isSignedIn = true
        await offline.sessionChanged()

        #expect(await offline.saved()?.tickets.map(\.id) == ["t_1"])
    }
}

@MainActor
@Suite("Boletos: mis boletos")
struct TicketsListTests {
    private let session = FixedSession(isSignedIn: true)
    private let changes = RegistrationChangeCounter()

    private func list(
        _ repository: FakeTicketsRepository,
        store: MemoryTicketStore = MemoryTicketStore(),
        scope: TicketsViewModel.Scope = .all
    ) -> TicketsViewModel {
        TicketsViewModel(
            scope: scope,
            repository: repository,
            offline: OfflineTickets(store: store, session: session),
            session: session,
            changes: changes,
            now: { Sample.now }
        )
    }

    @Test func aCancelledRefreshIsNotWithoutSignal() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1", sessionId: "se_1")])
        let model = list(repository)
        await model.load()
        let shown = model.state
        #expect(shown.value != nil)
        // La pantalla dejó de verse a medio refresco: no es «Sin conexión. Son los boletos guardados…».
        await repository.setFailure(URLError(.cancelled))
        await model.load()
        #expect(model.savedNote == nil)
        #expect(model.state == shown)
    }

    @Test func withSignalTheyComeFromTheAPIAndAreSaved() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1", sessionId: "se_1"), ticket("t_2", kind: .pass)])
        let store = MemoryTicketStore()
        let model = list(repository, store: store)

        await model.load()

        let group = try? #require(model.state.value?.first)
        #expect(model.state.value?.count == 1)
        #expect(group?.title == "Retiro de jóvenes")
        #expect(group?.tickets.map(\.title) == ["Pase de Ana López", "Boleto"])
        #expect(group?.tickets.last?.detail == "Función del viernes 18 de diciembre, 6:00 p.m. · Ana López y Luis Pérez")
        #expect(model.savedNote == nil)
        #expect(await store.saved?.tickets.map(\.id) == ["t_1", "t_2"])
    }

    @Test func withoutSignalTheSavedOnesShowWithTheirDate() async {
        let repository = FakeTicketsRepository(tickets: [], failing: true)
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1"), ticket("t_9", event: endedEvent)], savedAt: Sample.date("2026-12-12T15:12:00Z"), owner: "cuenta-1"))
        let model = list(repository, store: store)

        await model.load()

        #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_1"], "Los de eventos que ya terminaron no")
        #expect(model.savedNote == "Sin conexión. Son los boletos guardados el sábado 12 de diciembre, 9:12 a.m.")
    }

    @Test func anotherFailureAlsoShowsTheSavedOnes() async {
        let repository = FakeTicketsRepository(tickets: [])
        await repository.setFailure(AppError(.failed))
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.date("2026-12-12T15:12:00Z"), owner: "cuenta-1"))
        let model = list(repository, store: store)

        await model.load()

        #expect(model.state.value?.isEmpty == false)
        #expect(model.savedNote == "No pudimos actualizar tus boletos. Son los guardados el sábado 12 de diciembre, 9:12 a.m.")
    }

    @Test func withoutSignalAndNothingSavedItSaysSo() async {
        let model = list(FakeTicketsRepository(tickets: [], failing: true))

        await model.load()

        #expect(model.state.error?.reason == .offline)
    }

    @Test func aTicketVoidedMeanwhileStopsShowingWhenTheSignalReturns() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1"), ticket("t_2")])
        let store = MemoryTicketStore()
        let model = list(repository, store: store)
        await model.load()
        #expect(model.state.value?.first?.tickets.count == 2)

        // La API ya no lo da: se anuló.
        await repository.setTickets([ticket("t_2")])
        await model.load()

        #expect(model.state.value?.first?.tickets.map(\.id) == ["t_2"])
        #expect(await store.saved?.tickets.map(\.id) == ["t_2"], "Lo guardado también")
    }

    @Test func theTicketsOfAnotherAccountAreNeverShown() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1")])
        let store = MemoryTicketStore()
        let model = list(repository, store: store)
        await model.load()

        session.switchAccount()
        #expect(model.state == .loading, "Sin volver a cargar, lo de la cuenta anterior ya no se ve")
        await repository.setFailure(AppError(.offline))
        await model.load()

        #expect(model.state.error?.reason == .offline, "Sin señal, la otra cuenta no ve lo guardado de la anterior")
        #expect(await store.saved == nil)
    }

    /// Dos cargas: la primera se queda esperando, `meanwhile` cambia algo (como lo que hace que la pantalla
    /// vuelva a cargar) y la segunda contesta antes que la primera.
    private func twoLoads(
        meanwhile: () -> Void,
        newer: [Ticket],
        older: Result<[Ticket], AppError>,
        store: MemoryTicketStore
    ) async -> TicketsViewModel {
        let repository = HeldTicketsRepository()
        let model = TicketsViewModel(
            scope: .all,
            repository: repository,
            offline: OfflineTickets(store: store, session: session),
            session: session,
            changes: changes,
            now: { Sample.now }
        )
        let first = Task { await model.load() }
        await repository.answers.requested()
        meanwhile()
        let second = Task { await model.load() }
        await repository.answers.requested(2)
        await repository.answers.answerNewest(newer)
        await second.value
        switch older {
        case .success(let tickets): await repository.answers.answer(tickets)
        case .failure(let error): await repository.answers.fail(error)
        }
        await first.value
        return model
    }

    @Test func anOlderAnswerDoesNotReplaceTheNewOne() async {
        let store = MemoryTicketStore()
        let model = await twoLoads(meanwhile: { changes.record() }, newer: [ticket("t_1"), ticket("t_2")], older: .success([ticket("t_1")]), store: store)

        #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_1", "t_2"])
        #expect(await store.saved?.tickets.map(\.id) == ["t_1", "t_2"], "Lo viejo tampoco se guarda encima")
    }

    @Test func anAnswerForTheSessionBeforeDoesNotHideTheNewOne() async {
        let store = MemoryTicketStore()
        let model = await twoLoads(meanwhile: { session.switchAccount() }, newer: [ticket("t_2")], older: .success([ticket("t_1")]), store: store)

        #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_2"])
        #expect(await store.saved?.tickets.map(\.id) == ["t_2"])
    }

    @Test func anOlderFailureDoesNotReplaceTheNewOne() async {
        let changesMeanwhile: [() -> Void] = [{ changes.record() }, { session.switchAccount() }]
        for change in changesMeanwhile {
            let model = await twoLoads(meanwhile: change, newer: [ticket("t_2")], older: .failure(AppError(.offline)), store: MemoryTicketStore())

            #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_2"])
            #expect(model.savedNote == nil, "No dice «Sin conexión»: lo que se ve es de la API")
        }
    }

    @Test func theTicketsOfAPastRegistrationAreStillSeen() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1", registrationId: "r_old", event: endedEvent), ticket("t_2", event: endedEvent)])
        let model = list(repository, scope: .registration("r_old"))

        await model.load()

        #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_1"])
        #expect(model.state.value?.first?.tickets.first?.detail == "El evento ya terminó · Ana López y Luis Pérez")
        #expect(await repository.includePastRequests == [true])

        // En «Mis boletos», no: solo los que sirven.
        let all = list(repository)
        await all.load()
        #expect(all.state == .empty)
        #expect(await repository.includePastRequests == [true, false])
    }

    @Test func voidedTicketsAreNotListed() async {
        let model = list(FakeTicketsRepository(tickets: [ticket("t_1", status: .void), ticket("t_2")]))
        await model.load()
        #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_2"])

        let ofRegistration = list(FakeTicketsRepository(tickets: [ticket("t_1", status: .void), ticket("t_2")]), scope: .registration("r_1"))
        await ofRegistration.load()
        #expect(ofRegistration.state.value?.flatMap(\.tickets).map(\.id) == ["t_2"])
    }

    @Test func theTicketsOfARegistration() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1"), ticket("t_2", registrationId: "r_2")])
        let model = list(repository, scope: .registration("r_2"))

        await model.load()

        #expect(model.navigationTitle == "Boletos")
        #expect(model.state.value?.flatMap(\.tickets).map(\.id) == ["t_2"])
    }

    @Test func withoutASessionItAsksToSignIn() async {
        session.isSignedIn = false
        let model = list(FakeTicketsRepository())
        await model.load()
        #expect(model.state.error?.reason == .unauthenticated)
    }
}

@MainActor
@Suite("Boletos: un boleto")
struct TicketTests {
    private let session = FixedSession(isSignedIn: true)

    private func open(
        _ ticket: Ticket,
        repository: any TicketsRepository & WalletPassRepository = FakeTicketsRepository(),
        passes: (any WalletPassRepository)? = nil,
        store: MemoryTicketStore = MemoryTicketStore(),
        wallet: Bool = true
    ) -> TicketViewModel {
        TicketViewModel(
            ticket: ticket,
            repository: repository,
            passes: passes ?? repository,
            offline: OfflineTickets(store: store, session: session),
            session: session,
            isWalletEnabled: { wallet },
            now: { Sample.now }
        )
    }

    @Test func showsWhoGoesInAndWhen() {
        let content = open(ticket("t_1", sessionId: "se_1")).content
        #expect(content.title == "Retiro de jóvenes")
        #expect(content.kind == "Boleto")
        #expect(content.date == "Viernes 18 de diciembre al domingo 20 de diciembre")
        #expect(content.time == "Función del viernes 18 de diciembre, 6:00 p.m.", "Con el día: dos funciones a la misma hora no se ven iguales")
        #expect(content.holders == "Ana López y Luis Pérez")
        #expect(content.code == "AMS1.k.t_1.s")
        #expect(content.validity == .valid)
        #expect(content.progress == nil)
    }

    @Test func singleUseCountsEachPersonOnce() {
        // «Función con boleto»: el servicio guarda la entrada sin función ni día.
        let one = ticket("t_1", sessionId: "se_1", checkins: [checkin("a_1", .singleUse, at: "2026-12-19T00:05:00Z")])
        #expect(open(one).content.validity == .valid, "Falta Luis: el QR no se atenúa")
        #expect(open(one).content.progress == "Ya entraron 1 de 2")

        let both = ticket("t_1", sessionId: "se_1", checkins: [
            checkin("a_1", .singleUse, at: "2026-12-19T00:05:00Z"),
            checkin("a_2", .singleUse, at: "2026-12-19T00:09:00Z"),
        ])
        #expect(open(both).content.validity == .used("Ya se usó para entrar el viernes 18 de diciembre, 6:09 p.m."))
        #expect(open(both).content.progress == nil)

        // Sin personas en el boleto no hay «todos».
        let nobody = ticket("t_1", checkins: [checkin("a_1", .singleUse, at: "2026-12-19T00:05:00Z")], holders: [])
        #expect(open(nobody).content.validity == .valid)

        // Alguien que no es de este boleto no cuenta.
        let stranger = ticket("t_1", checkins: [checkin("a_1", .singleUse, at: "2026-12-19T00:05:00Z"), checkin("a_9", .singleUse, at: "2026-12-19T00:06:00Z")])
        #expect(open(stranger).content.validity == .valid)
    }

    @Test func perSessionCountsTheTicketsSession() {
        let one = ticket("t_1", sessionId: "se_1", checkins: [checkin("a_1", .perSession, at: "2026-12-19T00:05:00Z", session: "se_1")])
        #expect(open(one).content.validity == .valid)
        #expect(open(one).content.progress == "A esta función ya entraron 1 de 2")

        let both = ticket("t_1", sessionId: "se_1", checkins: [
            checkin("a_1", .perSession, at: "2026-12-19T00:05:00Z", session: "se_1"),
            checkin("a_2", .perSession, at: "2026-12-19T00:06:00Z", session: "se_1"),
        ])
        #expect(open(both).content.validity == .used("Ya se usó para entrar a esta función el viernes 18 de diciembre, 6:06 p.m."))

        // Las de otra función no cuentan para esta.
        let other = ticket("t_1", sessionId: "se_1", checkins: [
            checkin("a_1", .perSession, at: "2026-12-12T00:05:00Z", session: "se_0"),
            checkin("a_2", .perSession, at: "2026-12-12T00:06:00Z", session: "se_0"),
        ])
        #expect(open(other).content.validity == .valid)
        #expect(open(other).content.progress == nil)

        // Sin función en el boleto, cuentan las de hoy.
        let today = ticket("t_1", checkins: [
            checkin("a_1", .perSession, at: "2026-12-12T15:00:00Z", session: "se_3"),
            checkin("a_2", .perSession, at: "2026-12-11T15:00:00Z", session: "se_2"),
        ])
        #expect(open(today).content.progress == "Hoy ya entraron 1 de 2")
    }

    @Test func perDayCountsToday() {
        let ana = [Ticket.Holder(attendeeId: "a_1", name: "Ana López", personId: "p_1")]
        // Un pase de congreso: lo de ayer no cuenta para hoy, y se ven sus entradas.
        let yesterday = ticket("t_2", kind: .pass, checkins: [checkin("a_1", .perDay, at: "2026-12-11T15:42:00Z", day: "d_1")], holders: ana)
        #expect(open(yesterday).content.validity == .valid)
        #expect(open(yesterday).content.entries == ["Entró el viernes 11 de diciembre, 9:42 a.m."])

        // Hoy ya entró: se dice, sin atenuar el QR (el congreso deja volver a entrar).
        let today = ticket("t_2", kind: .pass, checkins: [checkin("a_1", .perDay, at: "2026-12-12T15:42:00Z", day: "d_2")], holders: ana)
        #expect(open(today).content.validity == .valid)
        #expect(open(today).content.progress == "Hoy ya entró; la última entrada fue el sábado 12 de diciembre, 9:42 a.m.")
        let everyone = ticket("t_1", checkins: [
            checkin("a_1", .perDay, at: "2026-12-12T15:40:00Z", day: "d_2"),
            checkin("a_2", .perDay, at: "2026-12-12T15:42:00Z", day: "d_2"),
        ])
        #expect(open(everyone).content.validity == .valid)
        #expect(open(everyone).content.progress == "Hoy ya entraron todos; la última entrada fue el sábado 12 de diciembre, 9:42 a.m.")

        let group = ticket("t_1", checkins: [checkin("a_2", .perDay, at: "2026-12-12T15:42:00Z", day: "d_2")])
        #expect(open(group).content.validity == .valid)
        #expect(open(group).content.progress == "Hoy ya entraron 1 de 2")
        #expect(open(group).content.entries.isEmpty, "Las entradas una por una, solo en un pase")
    }

    @Test func anEntryOfAModeTheAppDoesNotKnowDoesNotCount() {
        let unknown = ticket("t_1", checkins: [checkin("a_1", .unknown, at: "2026-12-12T15:00:00Z"), checkin("a_2", .unknown, at: "2026-12-12T15:00:00Z")])
        #expect(open(unknown).content.validity == .valid)
        #expect(open(unknown).content.progress == nil)
    }

    @Test func aStatusTheAppDoesNotKnowIsNeitherValidNorVoid() {
        let model = open(ticket("t_1", status: .unknown))
        #expect(model.content.validity == .unconfirmed)
        #expect(!model.canShare)
        #expect(!model.showsWallet)
    }

    @Test func aCancelledOrEndedEventSaysSo() {
        let cancelled = open(ticket("t_1", event: cancelledEvent))
        #expect(cancelled.content.validity == .eventCancelled)
        #expect(!cancelled.canShare)
        #expect(!cancelled.showsWallet)

        let ended = open(ticket("t_1", event: endedEvent))
        #expect(ended.content.validity == .eventEnded)
        #expect(!ended.canShare)
        #expect(!ended.showsWallet)
    }

    @Test func withAnotherSessionTheTitleNamesNobody() {
        let model = open(ticket("t_1", kind: .pass))
        #expect(model.navigationTitle == "Pase de Ana López")
        session.switchAccount()
        #expect(model.navigationTitle == "Boleto")
    }

    @Test func withSignalTheAPIDecides() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1", status: .void)])
        let store = MemoryTicketStore(saved: SavedTickets(tickets: [ticket("t_1")], savedAt: Sample.now, owner: "cuenta-1"))
        let model = open(ticket("t_1"), repository: repository, store: store)
        #expect(model.content.validity == .valid)

        await model.refresh()

        #expect(model.content.validity == .void, "Un boleto anulado deja de verse como válido")
        #expect(!model.canShare)
        #expect(!model.showsWallet)
        #expect(await store.saved?.tickets.isEmpty == true, "Y deja de estar guardado")
    }

    @Test func withoutSignalItStaysAsItWas() async {
        let model = open(ticket("t_1"), repository: FakeTicketsRepository(failing: true))
        await model.refresh()
        #expect(model.isOffline)
        #expect(model.content.validity == .valid)
    }

    @Test func sharingShowsTheLinkOnceAndForgetsIt() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1")])
        let store = MemoryTicketStore()
        let model = open(ticket("t_1"), repository: repository, store: store)
        #expect(model.canShare)

        await model.share()
        #expect(model.shareURL?.absoluteString == "https://somosamistad.org/boleto/tok_share_1")

        model.shareClosed()
        #expect(model.shareURL == nil, "La dirección no se guarda: al cerrar la hoja se olvida")
        #expect(await store.saves == 0, "Nada se guarda en el teléfono")
        #expect(await repository.shareRequests == ["t_1"])
    }

    @Test func onlyActiveTicketsOfMyFamilyAreShared() async {
        #expect(!open(ticket("t_1", shared: true)).canShare, "Uno que me compartieron no se vuelve a compartir")
        #expect(!open(ticket("t_1", status: .void)).canShare)
        #expect(!open(ticket("t_1", event: endedEvent)).canShare)

        let repository = FakeTicketsRepository(tickets: [ticket("t_1")])
        let model = open(ticket("t_1"), repository: repository)
        let first = Task { await model.share() }
        let second = Task { await model.share() }
        await first.value
        await second.value
        #expect(await repository.shareRequests.count == 1, "Tocar dos veces no pide dos enlaces")
    }

    @Test func aShareThatFailsSaysWhy() async {
        let offline = open(ticket("t_1"), repository: FakeTicketsRepository(failing: true))
        await offline.share()
        #expect(offline.notice?.message == "Sin conexión. Para compartir el boleto necesitas internet.")
        #expect(offline.shareURL == nil)

        // La API no deja compartirlo (no es de mi familia).
        let notMine = open(ticket("t_x"), repository: FakeTicketsRepository(tickets: []))
        await notMine.share()
        #expect(notMine.notice?.message == "Este boleto no se puede compartir desde tu cuenta: solo los adultos de la familia que lo registró.")
    }

    @Test func appleWalletOnlyWithTheFlag() async {
        #expect(!open(ticket("t_1"), wallet: false).showsWallet)
        let repository = FakeTicketsRepository()
        let off = open(ticket("t_1"), repository: repository, wallet: false)
        await off.addToWallet()
        #expect(await repository.passRequests.isEmpty)

        let on = open(ticket("t_1"), repository: repository)
        #expect(on.showsWallet)
        await on.addToWallet()
        #expect(on.walletPass?.data == Data("pkpass:t_1".utf8))
        on.walletClosed()
        #expect(on.walletPass == nil)
    }

    @Test func appleWalletErrorsHaveTheirText() async {
        let repository = FakeTicketsRepository()
        let model = open(ticket("t_1"), repository: repository)

        await repository.setPassFailure(AppError(.failed, code: "not_configured"))
        await model.addToWallet()
        #expect(model.notice?.message == "Apple Wallet todavía no está disponible para los boletos de Amistad.")

        await repository.setPassFailure(AppError(.failed, code: "not_found"))
        await model.addToWallet()
        #expect(model.notice?.message == "Este boleto ya no está en tu cuenta.")

        await repository.setPassFailure(AppError(.offline))
        await model.addToWallet()
        #expect(model.notice?.message == "Sin conexión. El pase se baja de internet; tu boleto sigue abriendo aquí sin señal.")

        model.walletFailed()
        #expect(model.notice?.message == "El pase no se pudo abrir. Inténtalo de nuevo.")
    }

    @Test func whatArrivesWithAnotherSessionIsNotShown() async {
        let held = HeldTicketsRepository()
        let store = MemoryTicketStore()
        let model = open(ticket("t_1"), repository: held, store: store)
        await OfflineTickets(store: store, session: session).save([ticket("t_1")], at: Sample.now, generation: session.generation)

        // El enlace de compartir.
        let sharing = Task { await model.share() }
        await held.shares.requested()
        session.switchAccount()
        await held.shares.answer(TicketShareLink(url: URL(string: "https://somosamistad.org/boleto/tok")!, expiresAt: Sample.now))
        await sharing.value
        #expect(model.shareURL == nil)

        // Su error, el pase de Wallet y el boleto al día, con otra sesión: nada se muestra ni se guarda.
        let other = open(ticket("t_1"), repository: held, store: store)
        let failing = Task { await other.share() }
        await held.shares.requested()
        session.switchAccount()
        await held.shares.fail(AppError(.offline))
        await failing.value
        #expect(other.notice == nil)

        let wallet = open(ticket("t_1"), repository: held)
        let adding = Task { await wallet.addToWallet() }
        await held.passes.requested()
        session.switchAccount()
        await held.passes.answer(Data("pkpass".utf8))
        await adding.value
        #expect(wallet.walletPass == nil)

        let refreshed = open(ticket("t_1"), repository: held, store: store)
        await OfflineTickets(store: store, session: session).save([ticket("t_1")], at: Sample.now, generation: session.generation)
        let refreshing = Task { await refreshed.refresh() }
        await held.fresh.requested()
        session.switchAccount()
        await held.fresh.answer(ticket("t_1", status: .void))
        await refreshing.value
        #expect(refreshed.ticket.status == .active, "No se muestra")
    }

    @Test func tappingWalletTwiceDownloadsOnePass() async {
        let held = HeldTicketsRepository()
        let model = open(ticket("t_1"), repository: held)
        let one = Task { await model.addToWallet() }
        let two = Task { await model.addToWallet() }
        await held.passes.requested()
        for _ in 0 ..< 50 { await Task.yield() }
        await held.passes.answer(Data("pkpass".utf8))
        await held.passes.answer(Data("pkpass".utf8))
        await one.value
        await two.value
        let first = model.walletPass?.id
        #expect(first != nil)

        // Con la hoja abierta, otro toque no baja otro.
        let again = Task { await model.addToWallet() }
        for _ in 0 ..< 50 { await Task.yield() }
        await held.passes.answer(Data("otro".utf8))
        await again.value
        #expect(model.walletPass?.id == first)
    }

    @Test func closingWalletRemembersIfItWasAdded() async {
        let model = open(ticket("t_1"))
        await model.addToWallet()
        model.walletClosed(added: false)
        #expect(!model.isInWallet)
        await model.addToWallet()
        model.walletClosed(added: true)
        #expect(model.isInWallet)
        #expect(model.walletPass == nil)
    }

    @Test func whatIsNotAPassIsNotOpenedAndSaysSo() async {
        // La API (o algo en medio) contesta otra cosa: no se le entrega a Wallet.
        let api = RecordingAPI(respondFile: { _ in RecordedResponse(body: Data(#"{"ok": true}"#.utf8)) })
        let model = open(ticket("t_1"), passes: RegistrationFeature.liveWalletPassRepository(api: api.client))

        await model.addToWallet()

        #expect(model.walletPass == nil)
        #expect(model.notice?.message == "Lo que llegó no es un pase de Apple Wallet. Inténtalo más tarde.")
    }

    @Test func anotherSessionDoesNotSeeTheTicket() async {
        let repository = FakeTicketsRepository(tickets: [ticket("t_1")])
        let model = open(ticket("t_1"), repository: repository)
        session.switchAccount()

        #expect(model.sessionChanged)
        #expect(!model.canShare)
        #expect(!model.showsWallet)
        await model.share()
        await model.refresh()
        #expect(await repository.shareRequests.isEmpty)
        #expect(await repository.ticketRequests.isEmpty)
    }
}

@MainActor
@Suite("Boletos: un boleto compartido")
struct SharedTicketTests {
    private let session = FixedSession(isSignedIn: false)
    private let changes = RegistrationChangeCounter()
    private let store = MemoryTicketStore()

    private func open(_ repository: any TicketsRepository, token: String = "tok_1") -> SharedTicketViewModel {
        SharedTicketViewModel(
            token: token,
            repository: repository,
            offline: OfflineTickets(store: store, session: session),
            session: session,
            changes: changes,
            now: { Sample.now }
        )
    }

    /// El enlace de ejemplo, como otro estado.
    private func shared(
        claimed: Bool = false, mine: Bool = false, status: TicketStatus = .active, event: RegisteredEvent = SharedTicket.sample.event
    ) -> SharedTicket {
        let sample = SharedTicket.sample
        return SharedTicket(
            code: sample.code, kind: sample.kind, status: status, holderNames: sample.holderNames,
            sessionStartsAt: sample.sessionStartsAt, event: event, expiresAt: sample.expiresAt, claimed: claimed, mine: mine
        )
    }

    /// Uno de mis boletos con el código del enlace de ejemplo.
    private func mine(shared: Bool) -> Ticket {
        let base = ticket("t_mine", shared: shared)
        return Ticket(
            id: base.id, code: SharedTicket.sample.code, kind: base.kind, status: base.status, holders: base.holders,
            checkins: [], registrationId: base.registrationId, sessionId: nil, sessionStartsAt: nil, shared: shared, event: base.event
        )
    }

    @Test func itIsSeenWithoutAnAccount() async {
        let model = open(FakeTicketsRepository())
        await model.load()
        let content = try? #require(model.state.value)
        #expect(content?.title == "Retiro de jóvenes")
        #expect(content?.time == "Función del viernes 18 de diciembre, 6:00 p.m.")
        #expect(content?.holders == "Luis Pérez y Sofía Pérez")
        #expect(content?.expires == "El enlace abre hasta el lunes 21 de diciembre, 12:00 a.m.")
        #expect(model.canSave)
        #expect(model.standingText == nil)
    }

    @Test func savingWithoutASessionSignsInAndSavesWhenSignInCloses() async {
        let repository = FakeTicketsRepository()
        let model = open(repository)
        await model.load()

        await model.save()
        #expect(model.sheet == .signIn)
        #expect(await repository.claimRequests.isEmpty, "Sin cuenta no se guarda")

        // Entra y se cierra «Iniciar sesión»: se guarda ya, sin esperar el perfil.
        session.isSignedIn = true
        model.sheet = nil
        await model.signInClosed()

        #expect(await repository.claimRequests == ["tok_1"])
        #expect(model.isSaved)
        #expect(model.standingText == "Guardado en tus boletos: abre sin internet.")
        #expect(changes.version == 1)
        #expect(await store.saved?.tickets.map(\.code) == [SharedTicket.sample.code], "Y abre sin internet")
    }

    @Test func closingSignInWithoutEnteringDoesNotSaveLater() async {
        let repository = FakeTicketsRepository()
        let model = open(repository)
        await model.load()
        await model.save()

        model.sheet = nil
        await model.signInClosed()
        session.isSignedIn = true
        await model.signInClosed()

        #expect(await repository.claimRequests.isEmpty)
    }

    @Test func onlyAClosedSignInThatSaveOpenedSaves() async {
        let repository = FakeTicketsRepository()
        let model = open(repository)
        await model.load()
        session.isSignedIn = true
        await model.signInClosed()
        #expect(await repository.claimRequests.isEmpty, "Nadie pidió guardar")

        session.isSignedIn = false
        await model.save()
        session.isSignedIn = true
        await model.signInClosed()
        #expect(await repository.claimRequests.isEmpty, "La hoja sigue abierta")
        model.sheet = nil
        await model.signInClosed()
        #expect(await repository.claimRequests == ["tok_1"])
    }

    @Test func aLinkAlreadySavedSaysSoAndOffersToSignIn() async {
        let repository = FakeTicketsRepository(tickets: [mine(shared: true)], shared: ["tok_1": shared(claimed: true)])
        let model = open(repository)
        await model.load()

        #expect(model.standing == .claimedElsewhere)
        #expect(model.standingText == "Este pase ya se guardó en una cuenta. Si es la tuya, inicia sesión para verlo en tus boletos.")
        #expect(!model.canSave)
        #expect(model.canSignIn)

        // Entra quien lo guardó: el enlace se pide otra vez con su sesión y la API dice que ya es suyo.
        model.signIn()
        #expect(model.sheet == .signIn)
        await repository.setShared(shared(claimed: true, mine: true), token: "tok_1")
        session.isSignedIn = true
        model.sheet = nil
        await model.signInClosed()
        #expect(model.standing == .mine)
        #expect(model.standingText == "Este boleto ya es tuyo: está en tus boletos.")
        #expect(!model.canSignIn)
        #expect(await repository.claimRequests.isEmpty)
        #expect(await repository.sharedRequests == ["tok_1", "tok_1"])
        #expect(await repository.ticketsRequests == 0, "Ya no se buscan mis boletos para saberlo")
    }

    @Test func withASessionAClaimedLinkIsFromAnotherAccount() async {
        session.isSignedIn = true
        let model = open(FakeTicketsRepository(tickets: [], shared: ["tok_1": shared(claimed: true)]))
        await model.load()

        #expect(model.standingText == "Este boleto ya se guardó en otra cuenta: solo se puede guardar una vez.")
        #expect(!model.canSignIn)
        model.signIn()
        #expect(model.sheet == nil)
    }

    @Test func signingOutWhileCheckingDoesNotReopenSignIn() async {
        var held = HeldTicketsRepository()
        held.holdsShared = true
        let model = open(held)
        let loading = Task { await model.load() }
        await held.sharedAnswers.requested()
        await held.sharedAnswers.answer(.sample)
        await loading.value
        await model.save()
        #expect(model.sheet == .signIn)

        session.isSignedIn = true
        model.sheet = nil
        let closing = Task { await model.signInClosed() }
        await held.sharedAnswers.requested()
        session.isSignedIn = false
        await held.sharedAnswers.answer(.sample)
        await closing.value

        #expect(model.sheet == nil, "«Iniciar sesión» no se vuelve a abrir sola")
    }

    @Test func withASessionTheAPISaysItIsMine() async {
        session.isSignedIn = true
        // Lo guardé de este enlace antes: la API lo dice (`mine`), sin buscarlo entre mis boletos.
        let repository = FakeTicketsRepository(tickets: [], shared: ["tok_1": shared(claimed: true, mine: true)])
        let model = open(repository)
        await model.load()

        #expect(model.standing == .mine)
        #expect(!model.canSave)
        #expect(model.state.value?.status == nil, "Se muestra, con su QR")

        // Con otra sesión, lo que se supo ya no cuenta.
        session.switchAccount()
        #expect(model.standing == .claimedElsewhere)
    }

    @Test func myOwnLinkSaysItIsMineAndOpensIt() async {
        // El enlace de un boleto de mi familia, abierto por mí: la API dice `mine`. Antes la app buscaba el código entre
        // mis boletos (`tickets(includePast:)`); si no lo encontraba, ofrecía guardarlo.
        session.isSignedIn = true
        let repository = FakeTicketsRepository(tickets: [], shared: ["tok_1": shared(mine: true)])
        let model = open(repository)
        await model.load()

        #expect(model.standing == .mine)
        #expect(model.standingText == "Este boleto ya es tuyo: está en tus boletos.")
        #expect(!model.canSave, "No se ofrece reclamarlo")
        #expect(model.state.value?.isActive == true)
        #expect(model.state.value?.status == nil, "Se abre: el QR se ve")
        await model.save()
        #expect(await repository.claimRequests.isEmpty)
        #expect(await repository.ticketsRequests == 0, "Sin el rodeo de buscarlo entre mis boletos")
        #expect(changes.version == 0)
    }

    @Test func afterSigningInItAsksTheAPIBeforeSaving() async {
        let repository = FakeTicketsRepository(tickets: [], shared: ["tok_1": shared()])
        let model = open(repository)
        await model.load()
        await model.save()
        #expect(model.sheet == .signIn)

        // Con mi sesión, el enlace es de mi familia.
        await repository.setShared(shared(mine: true), token: "tok_1")
        session.isSignedIn = true
        model.sheet = nil
        await model.signInClosed()

        #expect(model.standing == .mine)
        #expect(await repository.claimRequests.isEmpty)
        #expect(await repository.ticketsRequests == 0)
    }

    @Test func tappingSaveTwiceSavesOnce() async {
        session.isSignedIn = true
        let repository = FakeTicketsRepository()
        let model = open(repository)
        await model.load()

        let one = Task { await model.save() }
        let two = Task { await model.save() }
        await one.value
        await two.value

        #expect(await repository.claimRequests.count == 1)
        #expect(changes.version == 1)
    }

    @Test func aSaveThatEndsWithAnotherSessionDoesNothing() async {
        session.isSignedIn = true
        let held = HeldTicketsRepository(mine: [])
        let model = open(held)
        await model.load()

        let saving = Task { await model.save() }
        await held.claims.requested()
        session.switchAccount()
        await held.claims.answer(ticket("t_shared", shared: true))
        await saving.value
        #expect(!model.isSaved)
        #expect(changes.version == 0)
        #expect(await store.saved == nil)

        let failing = Task { await model.save() }
        await held.claims.requested()
        session.switchAccount()
        await held.claims.fail(AppError(.failed, code: "not_found"))
        await failing.value
        #expect(model.notice == nil, "El error de otra sesión no se dice")
    }

    @Test func whatWasSavedWithAnotherSessionDoesNotCount() async {
        session.isSignedIn = true
        let model = open(FakeTicketsRepository())
        await model.load()
        await model.save()
        #expect(model.isSaved)

        session.switchAccount()
        #expect(!model.isSaved)
    }

    @Test func aLinkAlreadyUsedSaysSo() async {
        session.isSignedIn = true
        let repository = FakeTicketsRepository()
        let model = open(repository)
        await model.load()
        await repository.setFailure(AppError(.failed, code: "not_found"))

        await model.save()

        #expect(model.notice == "Este boleto ya se guardó en otra cuenta, o el enlace ya no abre.")
        #expect(!model.isSaved)
        #expect(changes.version == 0)
    }

    @Test func aLinkThatNoLongerOpensSaysSo() async {
        let model = open(FakeTicketsRepository(), token: "tok_viejo")
        await model.load()
        #expect(model.errorText == "Este enlace ya no abre: venció, se canceló o el evento ya terminó.")
    }

    @Test func anUnknownStatusOrACancelledEventCannotBeSaved() async {
        let unknown = open(FakeTicketsRepository(shared: ["tok_1": shared(status: .unknown)]))
        await unknown.load()
        #expect(unknown.state.value?.status == "No pudimos confirmar este boleto.")
        #expect(!unknown.canSave)

        let cancelled = open(FakeTicketsRepository(shared: ["tok_1": shared(event: cancelledEvent)]))
        await cancelled.load()
        #expect(cancelled.state.value?.status == "Este evento se canceló.")
        #expect(!cancelled.canSave)
    }

    @Test func aVoidedTicketCannotBeSaved() async {
        let voided = SharedTicket(
            code: "c", kind: .ticket, status: .void, holderNames: [], sessionStartsAt: nil,
            event: MyRegistration.samples[0].event, expiresAt: Sample.now, claimed: false
        )
        let model = open(FakeTicketsRepository(shared: ["tok_1": voided]))
        await model.load()
        #expect(model.state.value?.status == "Este boleto se anuló: ya no sirve para entrar.")
        #expect(!model.canSave)
    }
}
