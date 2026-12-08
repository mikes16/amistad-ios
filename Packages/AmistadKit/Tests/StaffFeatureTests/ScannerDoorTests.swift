import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Lo que salió de la revisión del PR #11 en la puerta: la fila rápida, el mismo teléfono enfrente, la red mala, lo que
/// tapa el escáner, el reloj y los días. Usan las piezas de `ScannerViewModelTests`.
@MainActor
@Suite("Servidores: escanear, la fila y el reloj")
struct ScannerDoorTests {
    /// r_1 (boleto `dev`) y r_3 (boleto `k2`): una persona cada uno.
    static let singles = [
        ScannerViewModelTests.registrations[0],
        RosterRegistration(
            id: "r_3", status: .confirmed, sessionId: nil, contactName: "Berta Solís", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_9", name: "Berta Solís", isActive: true)],
            tickets: [RosterTicket(id: "t_9", kind: .ticket, status: .active, codeHash: Vectors.rotatedHash, attendeeId: nil)],
            checkins: [], credentials: []
        ),
    ]

    func repository(_ registrations: [RosterRegistration] = singles, mode: CheckinMode = .singleUse) -> FakeStaffRepository {
        FakeStaffRepository(
            assignments: [
                CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(mode, day: 12)],
                CalendarDay(year: 2026, month: 12, day: 13): [scannerAssignment(mode, day: 13)],
            ],
            registrations: registrations
        )
    }

    @Test func aCodeReadWhileTheEntryBeforeIsWrittenIsReadAsSoonAsItCan() async {
        let t = ScannerViewModelTests()
        let (model, _) = await t.ready(repository())
        t.online.value = false
        await t.store.gate(true)
        let first = Task { await model.scanned(Vectors.dev) }
        await t.store.saves.requested()
        // La segunda persona ya pone su código mientras se escribe la entrada de la primera: no se lee ni se olvida.
        t.clock.now = t.clock.now.addingTimeInterval(0.05)
        await model.scanned(Vectors.rotated)
        await t.store.saves.answer(true)
        await first.value
        #expect(model.result?.detail == "Entrada registrada: Daniel Ramírez. Sin señal: se sube cuando vuelva.")
        model.dismiss()
        // En cuanto se puede, la siguiente lectura del segundo código cuenta (no quedó en el antirrebote).
        t.clock.now = t.clock.now.addingTimeInterval(0.5)
        await t.store.gate(false)
        await model.scanned(Vectors.rotated)
        #expect(model.result?.kind == .entered)
        #expect(await t.saved()?.scans.map(\.contactName) == ["Daniel Ramírez", "Berta Solís"])
    }

    @Test func whoJustPassedAndStillHoldsThePhoneIsNotReadAgainForTenSeconds() async {
        let t = ScannerViewModelTests()
        let (model, _) = await t.ready(repository())
        t.online.value = false
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered)
        let passed = model.signal
        t.clock.now = doorNow.addingTimeInterval(2.5)
        model.dismiss() // lo que hace la pantalla sola a los 2.5 s
        for seconds in [3.1, 6.0, 9.0, 12.4] {
            t.clock.now = doorNow.addingTimeInterval(seconds)
            await model.scanned(Vectors.dev)
            #expect(model.result == nil, "A los \(seconds) s")
            #expect(model.signal == passed, "Sin el sonido de error")
        }
        // Se retiró: más de 10 s después de quitarse, y más de 3 s sin leerlo, es otro escaneo.
        t.clock.now = doorNow.addingTimeInterval(16)
        await model.scanned(Vectors.dev)
        #expect(model.result?.title == "Ya entró")
    }

    @Test func withSomethingOnTopOfTheScannerNothingIsRead() async {
        let t = ScannerViewModelTests()
        let (model, _) = await t.ready(repository())
        model.isOnScreen = false // la búsqueda, el historial o un registro encima
        await model.scanned(Vectors.dev)
        #expect(model.result == nil)
        #expect(await t.saved()?.scans.isEmpty != false)
        model.isOnScreen = true
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered, "Lo tapado no cuenta para el antirrebote")
    }

    @Test func comingBackToTheScannerDoesNotOpenItAgain() async {
        let t = ScannerViewModelTests()
        let repository = repository()
        let (model, _) = await t.ready(repository)
        let downloads = await repository.rosterRequests.count
        let rules = await repository.assignmentRequests.count
        await model.open() // la pantalla vuelve a aparecer
        #expect(await repository.rosterRequests.count == downloads, "No se baja otra vez la lista completa")
        #expect(await repository.assignmentRequests.count == rules)
    }

    @Test func aBadNetworkDoesNotStopTheLine() async throws {
        let t = ScannerViewModelTests()
        let slow = GatedRoster()
        // La lista ya guardada (por otro camino) y el escáner sobre una red que no contesta.
        let fake = repository()
        let (model, _) = await t.ready(fake)
        let rosters = OfflineRosters(store: t.lists, session: t.session, repository: slow, now: { doorNow })
        let gated = ScannerViewModel(
            eventId: "ev_1", search: model.search, repository: fake, rosters: rosters,
            scans: ScanQueue(store: t.store, session: t.session, repository: fake, rosters: rosters, changes: ScanLog(), deviceId: nil),
            session: t.session, profile: { t.me.value }, refreshProfile: {}, crypto: SystemTicketCrypto(), isOnline: { true },
            now: { t.clock.now }, sleep: { _ in throw CancellationError() }, checkTimeout: { await t.timeout.wait() }
        )
        gated.isOnScreen = true
        let opening = Task { await gated.open() }
        await slow.pages.requested()
        await slow.pages.answer(page(Self.singles, serverTime: doorNow))
        await opening.value
        #expect(gated.stage == .scanning)

        // Un código que no está en la lista: se revisa en el servidor, que no contesta.
        let scanning = Task { await gated.scanned(Vectors.real) }
        await slow.pages.requested()
        #expect(gated.result?.kind == .checking)
        #expect(gated.result?.offersSearch == true)
        await t.timeout.expire()
        await scanning.value
        #expect(gated.result?.title == "No está en la lista")
        #expect(gated.result?.detail == "No está en la lista guardada y el servidor no contestó a tiempo: puede ser de otro evento, un registro cancelado o uno nuevo.")
        #expect(gated.result?.offersSearch == true)
        await slow.pages.answer(page([], serverTime: doorNow))

        // Otro, y quien escanea deja de esperar.
        gated.dismiss()
        t.clock.now = t.clock.now.addingTimeInterval(20)
        let other = Task { await gated.scanned(Vectors.real) }
        await slow.pages.requested()
        gated.stopChecking()
        await other.value
        #expect(gated.result?.title == "No está en la lista")
        #expect(gated.result?.detail == "No está en la lista guardada y el servidor no contestó a tiempo: puede ser de otro evento, un registro cancelado o uno nuevo.", "Sin esperar a la red")
        await slow.pages.answer(page([], serverTime: doorNow))
    }

    @Test func whenTheServerWasAskedItDoesNotSayMoreThanItKnows() async {
        // Con red y la lista al día, un código que sigue sin estar: puede ser de otro evento, de una función que no me
        // toca o un registro cancelado (la lista no trae los cancelados).
        let t = ScannerViewModelTests()
        let (model, _) = await t.ready(repository())
        t.online.value = true
        await model.scanned(Vectors.real)
        #expect(model.result?.title == "No está en la lista")
        #expect(model.result?.detail == "No está en la lista de este evento: puede ser de otro evento, de una función que no te toca o un registro cancelado.")
        #expect(model.result?.offersSearch == true)
    }

    @Test func aKeyThatIsStillUnknownAfterAskingMyPermissionsIsForged() async {
        let t = ScannerViewModelTests()
        t.me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez", events: t.me.value!.events, accessRequests: [], ticketKeys: [Vectors.devKey]
        )
        let asked = CallCount()
        let (model, _) = t.scanner(repository(), refreshProfile: { asked.value += 1 })
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()
        t.online.value = true
        // La API ya no da la llave `k2`: después de pedir mis permisos sigue sin conocerse.
        await model.scanned(Vectors.rotated)
        #expect(asked.value == 1)
        #expect(model.result?.title == "Código falso")
        #expect(model.signal?.passes == false)
    }

    @Test func rollingTheClockBackDoesNotReviveAnExpiredPermission() async {
        let t = ScannerViewModelTests()
        let expires = doorNow.addingTimeInterval(3_600)
        t.me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez",
            events: [
                staffEvent("ev_1", grants: [grant(.checkin, expiresAt: expires)], endsOn: CalendarDay(year: 2026, month: 12, day: 13)),
                staffEvent("ev_2", grants: [grant(.totals)]),
            ],
            accessRequests: [], ticketKeys: [Vectors.devKey, Vectors.rotatedKey]
        )
        let (model, _) = await t.ready(repository())
        #expect(model.stage == .scanning)
        t.clock.now = expires.addingTimeInterval(600)
        #expect(model.stage == .noPermission)
        t.clock.now = doorNow
        t.online.value = false
        await model.scanned(Vectors.dev)
        #expect(model.stage == .noPermission, "La hora que cuenta no va hacia atrás")
        #expect(model.result == nil)
    }

    @Test func aShiftIsOfADate() async {
        let t = ScannerViewModelTests()
        let repository = repository(mode: .perSession)
        let (first, _) = t.scanner(repository)
        await first.open()
        first.draftPoint = "Puerta 1"
        first.draftSession = "se_8"
        await first.startShift()
        #expect(first.stage == .scanning)
        // Al día siguiente no se terminó el turno: se vuelve a elegir, con el punto de ayer ya puesto.
        t.clock.now = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18)) ?? Date()
        let (next, _) = t.scanner(repository)
        await next.open()
        #expect(next.stage == .choosingShift)
        #expect(next.draftPoint == "Puerta 1")
        #expect(next.draftSession == nil, "La función de ayer no es de hoy")
        #expect(first.stage == .choosingShift, "Tampoco con el escáner abierto desde ayer")
    }

    @Test func aModeThisVersionDoesNotKnowDoesNotScan() async {
        let t = ScannerViewModelTests()
        let (model, _) = t.scanner(repository(mode: .unknown))
        await model.open()
        #expect(model.stage == .needsUpdate)
        await model.scanned(Vectors.dev)
        #expect(model.result == nil)
    }

    @Test func aCancelledRegistrationFromTheSearchSaysSo() async {
        // La búsqueda en el servidor trae también los cancelados (sus personas ya no tienen lugar).
        let t = ScannerViewModelTests()
        let (model, _) = await t.ready(repository())
        let cancelled = RosterRegistration(
            id: "r_c", status: .cancelled, sessionId: nil, contactName: "Ana Prueba", phoneLast4: nil, paymentState: .refunded,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_c", name: "Ana Prueba", isActive: false)],
            tickets: [], checkins: [], credentials: []
        )
        await model.manual(cancelled)
        #expect(model.result?.title == "No pasa")
        #expect(model.result?.detail == "Registro cancelado.")
    }

    @Test func aLongEventCanBeScannedAfterItsFirstTwoWeeks() async {
        // Un curso de 31 días; hoy es el día 21 y solo `staffAssignments(hoy)` trae la función de hoy.
        let t = ScannerViewModelTests()
        t.clock.now = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 18)) ?? Date()
        t.me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez",
            events: [staffEvent("ev_1", grants: [grant(.checkin)], startsOn: CalendarDay(year: 2026, month: 11, day: 18), endsOn: CalendarDay(year: 2026, month: 12, day: 18))],
            accessRequests: [], ticketKeys: [Vectors.devKey]
        )
        let today = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 19)) ?? Date()
        let assignment = StaffAssignment(
            id: "ev_1", title: LocalizedText(es: "Curso"), startsOn: CalendarDay(year: 2026, month: 11, day: 18),
            endsOn: CalendarDay(year: 2026, month: 12, day: 18), cancelled: false, ticketing: .perRegistration,
            checkinMode: .perSession, reentryAllowed: false, credentials: [], points: [], grants: [],
            days: [], sessions: [StaffSession(id: "se_hoy", title: nil, startsAt: today, endsAt: nil, dayId: nil, cancelled: false)]
        )
        let repository = FakeStaffRepository(
            assignments: [CalendarDay(year: 2026, month: 12, day: 8): [assignment]], registrations: Self.singles
        )
        let (model, _) = t.scanner(repository)
        await model.open()
        #expect(await repository.assignmentRequests.first == CalendarDay(year: 2026, month: 12, day: 8))
        #expect(model.sessionOptions.map(\.id) == ["se_hoy"])
        model.draftSession = "se_hoy"
        await model.startShift()
        #expect(model.stage == .scanning)
    }

    @Test func theLocalDayIsTheOneOfTheScanNotOfTheConfirmation() async throws {
        // Una entrada por día: se escanea un boleto de dos a las 11:59:50 p.m. y se confirma pasada la medianoche.
        let t = ScannerViewModelTests()
        t.clock.now = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 23, minute: 59, second: 50)) ?? Date()
        let (model, _) = await t.ready(repository(ScannerViewModelTests.registrations, mode: .perDay))
        t.online.value = false
        await model.scanned(Vectors.rotated)
        #expect(model.result?.kind == .choose)
        t.clock.now = t.clock.now.addingTimeInterval(20)
        await model.confirm()
        let scan = try #require(await t.saved()?.scans.first)
        #expect(scan.target == CheckinTarget(sessionId: nil, dayId: "d_12"))
    }
}
