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
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(-120))
        #expect(clock.notice == nil, "Dos minutos todavía no")
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(-300))
        #expect(clock.notice == "El reloj de este teléfono va 5 min atrasado: ajústalo.")
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(3 * 3_600))
        #expect(clock.notice == "El reloj de este teléfono va 3 h adelantado: ajústalo.")
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(-31 * 86_400))
        #expect(clock.notice == "El reloj de este teléfono va 31 días atrasado: ajústalo.")
        // Lo ajustaron: la siguiente medida lo quita.
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(10))
        #expect(clock.notice == nil)
    }

    @Test func theServerTimeCountsOnWithItsOwnClockWhileTheMeasureIsRecent() {
        let clock = serverClock()
        #expect(clock.serverNow() == nil)
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(30 * 86_400))
        ticks.now = doorNow.addingTimeInterval(600)
        #expect(clock.serverNow() == doorNow.addingTimeInterval(600), "La del servidor más lo que pasó, no la del teléfono")
        ticks.now = doorNow.addingTimeInterval(12 * 3_600 + 1)
        #expect(clock.serverNow() == nil, "Una medida de hace más de 12 h ya no sirve")
    }

    @Test func todayAndTheScannerSayIt() {
        let clock = serverClock()
        let today = TodayViewModel(repository: FakeStaffRepository(), session: FakeStaffSession(), profile: { nil }, clock: clock)
        #expect(today.clockNotice == nil)
        clock.noted(serverTime: doorNow, phoneTime: doorNow.addingTimeInterval(-300))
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

/// El plazo de 30 días de lo de otra cuenta, con la hora del servidor.
@MainActor
@Suite("Servidores: lo de otra cuenta con la hora del servidor")
struct OthersPendingServerTimeTests {
    let session = FakeStaffSession()
    let phone = Clock(doorNow)
    let ticks = Clock(doorNow)
    let presence = MemoryAccountPresence()

    @Test func movingThePhoneClockForwardDoesNotBringTheDeadlineCloser() async {
        let scans = ScanQueue(
            store: MemoryScanStore([StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [doorScan(1)])]),
            session: session, repository: FakeStaffRepository(), rosters: nil, deviceId: nil
        )
        let charges = PendingCharges(
            store: MemoryPendingChargeStore(), session: session, repository: FakeStaffRepository(),
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository())
        )
        let ticks = ticks
        let serverClock = ServerClock(elapsed: { .seconds(ticks.now.timeIntervalSince(doorNow)) })
        let phone = phone
        let model = OthersPendingViewModel(
            presence: presence, scans: scans, charges: charges, session: session, now: { phone.now }, serverClock: serverClock
        )
        await model.refresh()
        session.switchAccount()

        // Otra cuenta entra con el reloj 30 días adelantado; el servidor dice que pasó una hora.
        phone.now = doorNow.addingTimeInterval(30 * 86_400)
        serverClock.noted(serverTime: doorNow.addingTimeInterval(3_600), phoneTime: phone.now)
        await model.refresh()
        #expect(model.discardable == nil, "Con la hora del servidor no han pasado 30 días")

        // Sin una medida reciente, cuenta la del teléfono (como antes).
        ticks.now = doorNow.addingTimeInterval(13 * 3_600)
        await model.refresh()
        #expect(model.discardable?.owners == ["cuenta-1"])
    }
}
