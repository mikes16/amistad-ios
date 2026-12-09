import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

/// El reloj del teléfono contra el del servidor (`serverTime` de `staffMe` y de cada lote): se mide y se avisa, no se
/// corrige.
@MainActor
@Suite("Servidores: el reloj del teléfono")
struct ServerClockTests {
    /// Un reloj que no cambia con la hora del teléfono, que mueve la prueba.
    let ticks = Clock(doorNow)

    func serverClock() -> ServerClock {
        let ticks = ticks
        return ServerClock(elapsed: { .seconds(ticks.now.timeIntervalSince(doorNow)) })
    }

    @Test func pastTwoMinutesItSaysHowMuchAndWhichWay() {
        let clock = serverClock()
        #expect(clock.notice == nil, "Sin medida, nada")
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(-120), answeredAt: doorNow.addingTimeInterval(-120))
        #expect(clock.notice == nil, "Dos minutos todavía no")
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(-300), answeredAt: doorNow.addingTimeInterval(-300))
        #expect(clock.notice == "El reloj de este teléfono va 5 min atrasado: ajústalo.")
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(3 * 3_600), answeredAt: doorNow.addingTimeInterval(3 * 3_600))
        #expect(clock.notice == "El reloj de este teléfono va 3 h adelantado: ajústalo.")
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(-31 * 86_400), answeredAt: doorNow.addingTimeInterval(-31 * 86_400))
        #expect(clock.notice == "El reloj de este teléfono va 31 días atrasado: ajústalo.")
        // Lo ajustaron: la siguiente medida lo quita.
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(10), answeredAt: doorNow.addingTimeInterval(10))
        #expect(clock.notice == nil)
    }

    @Test func whatTheAnswerTookIsNotADifference() {
        // La petición salió a las 0 y la respuesta llegó 10 min después; el servidor la puso a los 5 (el teléfono va a
        // la hora): no hay diferencia.
        let clock = serverClock()
        clock.noted(serverTime: doorNow.addingTimeInterval(300), requestedAt: doorNow, answeredAt: doorNow.addingTimeInterval(600))
        #expect(clock.skew == 0)
        #expect(clock.notice == nil)
        // Medido al recibirla: la hora del servidor de ahora es la del punto medio más la mitad que tardó.
        #expect(clock.serverNow() == doorNow.addingTimeInterval(600))
    }

    @Test func theServerTimeCountsOnWithItsOwnClockWhileTheMeasureIsRecent() {
        let clock = serverClock()
        #expect(clock.serverNow() == nil)
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(30 * 86_400), answeredAt: doorNow.addingTimeInterval(30 * 86_400))
        ticks.now = doorNow.addingTimeInterval(600)
        #expect(clock.serverNow() == doorNow.addingTimeInterval(600), "La del servidor más lo que pasó, no la del teléfono")
        ticks.now = doorNow.addingTimeInterval(12 * 3_600 + 1)
        #expect(clock.serverNow() == nil, "Una medida de hace más de 12 h ya no sirve")
    }

    @Test func todayAndTheScannerSayIt() {
        let clock = serverClock()
        let today = TodayViewModel(repository: FakeStaffRepository(), session: FakeStaffSession(), profile: { nil }, clock: clock)
        #expect(today.clockNotice == nil)
        clock.noted(serverTime: doorNow, requestedAt: doorNow.addingTimeInterval(-300), answeredAt: doorNow.addingTimeInterval(-300))
        #expect(today.clockNotice == "El reloj de este teléfono va 5 min atrasado: ajústalo.")
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        let rosters = OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository)
        let scanner = ScannerViewModel(
            eventId: "ev_1",
            search: RosterViewModel(eventId: "ev_1", title: "", repository: repository, rosters: rosters, session: session, profile: { nil }),
            repository: repository, rosters: rosters,
            scans: ScanQueue(store: MemoryScanStore(), session: session, repository: repository, rosters: nil, deviceId: nil),
            session: session, profile: { nil }, refreshProfile: { true }, permissionTime: { doorNow },
            crypto: SystemTicketCrypto(), isOnline: { false }, clock: clock
        )
        #expect(scanner.clockNotice == "El reloj de este teléfono va 5 min atrasado: ajústalo.")
    }

    @Test func staffMeIsMeasuredWithThePhoneTimeEvenIfItWentBack() async {
        let clock = serverClock()
        let session = FakeStaffSession()
        let phone = Clock(doorNow)
        func answer(at serverTime: Date) -> StaffProfile {
            StaffProfile(personId: "p_1", name: "Daniel Ramírez", events: [], accessRequests: [], ticketKeys: [], serverTime: serverTime)
        }
        let repository = FakeStaffRepository(profile: answer(at: doorNow))
        let entry = StaffEntryViewModel(
            repository: repository, session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            serverClock: clock, now: { phone.now }
        )
        await entry.load()
        #expect(clock.notice == nil)
        // Alguien atrasa el reloj una hora: la hora de la entrada no va hacia atrás, pero la que se mide es la del teléfono.
        phone.now = doorNow.addingTimeInterval(-3_600)
        await repository.setProfile(answer(at: doorNow.addingTimeInterval(60)))
        await entry.load()
        #expect(clock.notice == "El reloj de este teléfono va 61 min atrasado: ajústalo.")
    }

    @Test func eachStaffMeAnswerIsMeasuredAgainstThePhoneTimeAsItIs() async {
        let clock = serverClock()
        let session = FakeStaffSession()
        let phone = Clock(doorNow)
        // La hora de la entrada no va hacia atrás; la que se mide es la del teléfono tal cual.
        let answer = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez", events: [], accessRequests: [], ticketKeys: [],
            serverTime: doorNow.addingTimeInterval(600)
        )
        let repository = FakeStaffRepository(profile: answer)
        let entry = StaffEntryViewModel(
            repository: repository, session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            serverClock: clock, now: { phone.now }
        )
        await entry.load()
        #expect(clock.notice == "El reloj de este teléfono va 10 min atrasado: ajústalo.")
        #expect(clock.serverNow() == doorNow.addingTimeInterval(600))
    }
}

/// El plazo de 30 días de lo de otra cuenta, solo con la hora del servidor medida en esta sesión de la app.
@MainActor
@Suite("Servidores: lo de otra cuenta con la hora del servidor")
struct OthersPendingServerTimeTests {
    let session = FakeStaffSession()
    let phone = Clock(doorNow)
    let ticks = Clock(doorNow)
    let presence = MemoryAccountPresence()

    func setUp() -> (ScanQueue, PendingCharges) {
        let scans = ScanQueue(
            store: MemoryScanStore([StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [doorScan(1)])]),
            session: session, repository: FakeStaffRepository(), rosters: nil, deviceId: nil
        )
        let charges = PendingCharges(
            store: MemoryPendingChargeStore(), session: session, repository: FakeStaffRepository(),
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository())
        )
        return (scans, charges)
    }

    @Test func atLaunchWithoutAServerTimeNothingIsNotedNorOffered() async {
        let (scans, charges) = setUp()
        let ticks = ticks
        // La cuenta 1 estuvo aquí (hora del servidor).
        let first = OthersPendingViewModel(presence: presence, scans: scans, charges: charges, session: session, serverNow: { doorNow })
        await first.refresh()
        session.switchAccount()
        let saved = await presence.load()

        // Otro arranque de la app (sin medida) con otra cuenta y el reloj del teléfono 31 días adelantado.
        let serverClock = ServerClock(elapsed: { .seconds(ticks.now.timeIntervalSince(doorNow)) })
        let model = OthersPendingViewModel(
            presence: presence, scans: scans, charges: charges, session: session, serverNow: { serverClock.serverNow() }
        )
        await model.refresh()
        #expect(model.discardable == nil, "Antes de que conteste staffMe no se ofrece")
        #expect(await presence.load() == saved, "Ni se anota la hora del teléfono")

        // staffMe contesta: en el servidor pasó una hora.
        serverClock.noted(serverTime: doorNow.addingTimeInterval(3_600), requestedAt: doorNow.addingTimeInterval(31 * 86_400),
                          answeredAt: doorNow.addingTimeInterval(31 * 86_400))
        await model.refresh()
        #expect(model.discardable == nil, "Con la hora del servidor no han pasado 30 días")
        #expect(await presence.load()["cuenta-2"] == doorNow.addingTimeInterval(3_600))

        // Una medida que ya no es reciente tampoco sirve: no se ofrece con la hora del teléfono.
        ticks.now = doorNow.addingTimeInterval(13 * 3_600)
        await model.refresh()
        #expect(model.discardable == nil)

        // A los 30 días del servidor, sí.
        serverClock.noted(serverTime: doorNow.addingTimeInterval(30 * 86_400), requestedAt: doorNow, answeredAt: doorNow)
        await model.refresh()
        #expect(model.discardable?.owners == ["cuenta-1"])
    }
}
