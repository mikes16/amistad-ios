import AmistadCore
import AmistadTestSupport
import Foundation
import Observation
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
            session: t.session, profile: { t.me.value }, refreshProfile: { true }, permissionTime: { t.seen.time(t.clock.now) },
            crypto: SystemTicketCrypto(), isOnline: { true },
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
        let (model, _) = t.scanner(repository(), refreshProfile: {
            asked.value += 1
            return true
        })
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

    @Test func aShiftOfASessionEndsWithItsSession() async {
        let t = ScannerViewModelTests()
        let repository = repository(mode: .perSession)
        let (first, _) = t.scanner(repository)
        await first.open()
        first.draftPoint = "Puerta 1"
        first.draftSession = "se_8"
        await first.startShift()
        #expect(first.stage == .scanning)
        // Al día siguiente no se terminó el turno, pero su función ya terminó: se vuelve a elegir, con el punto de ayer
        // ya puesto y diciendo por qué.
        t.clock.now = ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18)) ?? Date()
        let (next, _) = t.scanner(repository)
        await next.open()
        #expect(next.stage == .choosingShift)
        #expect(next.shiftNotice == ScannerViewModel.sessionEnded)
        #expect(next.draftPoint == "Puerta 1")
        #expect(next.draftSession == nil, "La función de ayer ya terminó")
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
        #expect(await repository.assignmentRequests.first == CalendarDay(year: 2026, month: 12, day: 7), "Desde ayer")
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

    // MARK: - Segunda revisión del PR #11

    /// Una hora del 12 o 13 de diciembre en la iglesia.
    func church(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? Date()
    }

    @Test func aKeyStillUnknownBecauseMyPermissionsDidNotArriveCannotBeCheckedItIsNotForged() async {
        let t = ScannerViewModelTests()
        // El teléfono solo tiene la llave `dev`; la API ya firma con `k2`.
        t.me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez", events: t.me.value!.events, accessRequests: [], ticketKeys: [Vectors.devKey]
        )
        let asked = CallCount()
        // Pedir mis permisos falló (red mala): la entrada sigue con lo que tenía, pero el servidor no contestó.
        let (model, _) = t.scanner(repository(), refreshProfile: {
            asked.value += 1
            return false
        })
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()
        t.online.value = true
        await model.scanned(Vectors.rotated)
        #expect(asked.value == 1)
        #expect(model.result?.title == "No se puede comprobar", "Un boleto legítimo no es «Código falso» porque falló la red")
        #expect(model.result?.tone == .caution)
        #expect(model.result?.offersSearch == true, "Buscar a mano")
        #expect(model.result?.detail == "Este código se firmó con una llave que este teléfono no conoce y el servidor no contestó. Búscalo a mano.")
        #expect(await t.saved()?.scans.isEmpty != false)
    }

    @Test func aTicketOfYesterdaysSessionDoesNotPassToday() async {
        // Una entrada por día; hoy es el 13 y el boleto es de la función de ayer a las 6 p.m.
        let t = ScannerViewModelTests()
        t.clock.now = church(13, 19)
        let yesterdays = RosterRegistration(
            id: "r_y", status: .confirmed, sessionId: "se_6", contactName: "Ana Torres", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_y", name: "Ana Torres", isActive: true)],
            tickets: [RosterTicket(id: "t_y", kind: .ticket, status: .active, codeHash: Vectors.devHash, attendeeId: nil)],
            checkins: [], credentials: []
        )
        let repository = repository([yesterdays], mode: .perDay)
        let (model, _) = await t.ready(repository)
        #expect(await repository.assignmentRequests == [12, 13].map { CalendarDay(year: 2026, month: 12, day: $0) }, "Desde ayer")
        t.online.value = false
        await model.scanned(Vectors.dev)
        #expect(model.result?.title == "No pasa")
        #expect(model.result?.detail == "El boleto es de otro día.", "Como la API")
        #expect(await t.saved()?.scans.isEmpty != false)
    }

    @Test func pastMidnightTheShiftOfASessionThatIsStillOnKeepsScanning() async throws {
        let t = ScannerViewModelTests()
        t.clock.now = church(12, 20, 30)
        let (model, _) = t.scanner(repository(mode: .perSession))
        await model.open()
        model.draftPoint = "Puerta 1"
        model.draftSession = "se_8"
        await model.startShift()
        #expect(model.stage == .scanning)
        // La función de las 8 p.m. cruza la medianoche: el turno sigue y alguien llega tarde.
        t.clock.now = church(13, 0, 30)
        t.online.value = false
        #expect(model.stage == .scanning)
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered)
        #expect(try #require(await t.saved()?.scans.first).target == CheckinTarget(sessionId: "se_8", dayId: nil))
        #expect(model.shiftSummary?.hasSuffix(StaffText.dayInSentence(CalendarDay(year: 2026, month: 12, day: 12)).capitalizedFirst) == true, "El día de su función")
        model.dismiss()
        // Terminó (6 h después de empezar, sin hora de fin): se dice y se vuelve a elegir.
        t.clock.now = church(13, 2, 1)
        await model.scanned(Vectors.rotated)
        #expect(model.result == nil)
        #expect(model.stage == .choosingShift)
        #expect(model.shiftNotice == ScannerViewModel.sessionEnded)
        #expect(model.draftSession == nil, "Ya terminó: no se propone")
    }

    @Test func reopenedPastMidnightTheSessionStillOnContinuesAndIsOffered() async {
        let t = ScannerViewModelTests()
        t.clock.now = church(12, 20, 30)
        let repository = repository(mode: .perSession)
        let (first, _) = t.scanner(repository)
        await first.open()
        first.draftPoint = "Puerta 1"
        first.draftSession = "se_8"
        await first.startShift()
        // Se vuelve a abrir el escáner a las 12:05 a.m.
        t.clock.now = church(13, 0, 5)
        let (next, _) = t.scanner(repository)
        await next.open()
        #expect(next.stage == .scanning, "El turno guardado es de una función que sigue")
        next.changeShift()
        #expect(next.draftSession == "se_8")
        #expect(next.sessionOptions.map(\.id) == ["se_8"], "La de las 8 p.m. sigue; la de las 6 p.m. ya terminó")
    }

    @Test func withoutASessionTheDateChangeIsSaidAndTheShiftIsChosenAgain() async {
        let t = ScannerViewModelTests()
        t.clock.now = church(12, 23, 59)
        let (model, _) = await t.ready(repository())
        #expect(model.stage == .scanning)
        t.clock.now = church(13, 0, 1)
        t.online.value = false
        let told = Notified()
        withObservationTracking { _ = model.stage } onChange: { told.value = true }
        await model.scanned(Vectors.dev)
        #expect(told.value, "La pantalla se entera: nunca se deja de leer en silencio")
        #expect(model.result == nil)
        #expect(model.stage == .choosingShift)
        #expect(model.shiftNotice == ScannerViewModel.dateChanged)
        #expect(model.draftPoint == "Puerta 1")
        await model.startShift()
        #expect(model.stage == .scanning)
        #expect(model.shiftNotice == nil)
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered)
    }

    @Test func aScannerOpenedAgainWithTheClockBackDoesNotReviveAnExpiredPermission() async {
        let t = ScannerViewModelTests()
        let expires = doorNow.addingTimeInterval(3_600)
        t.me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez",
            events: [staffEvent("ev_1", grants: [grant(.checkin, expiresAt: expires)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))],
            accessRequests: [], ticketKeys: [Vectors.devKey, Vectors.rotatedKey]
        )
        let repository = repository()
        let (first, _) = await t.ready(repository)
        #expect(first.stage == .scanning)
        t.clock.now = expires.addingTimeInterval(600)
        #expect(first.stage == .noPermission)
        // Se sale del escáner, atrasan el reloj y se vuelve a abrir sin red: otro escáner, la misma hora que cuenta.
        t.clock.now = doorNow
        t.online.value = false
        let (again, _) = t.scanner(repository)
        await again.open()
        #expect(again.stage == .noPermission)
        await again.scanned(Vectors.dev)
        #expect(again.result == nil)
        #expect(await t.saved()?.scans.isEmpty != false)
    }

    // MARK: - Taquilla desde la puerta (7c)

    /// r_p: una persona, con el boleto `dev`, que debe $250.
    static let owing = RosterRegistration(
        id: "r_p", status: .pendingPayment, sessionId: nil, contactName: "Laura Méndez", phoneLast4: nil, paymentState: .pending,
        amountDueCents: 25000, attendees: [RosterAttendee(id: "a_p", name: "Laura Méndez", isActive: true)],
        tickets: [RosterTicket(id: "t_p", kind: .ticket, status: .active, codeHash: Vectors.devHash, attendeeId: nil)],
        checkins: [], credentials: []
    )

    func cashier(_ t: ScannerViewModelTests, boxOffice: Bool = true) {
        let grants = boxOffice ? [grant(.checkin), grant(.boxOffice)] : [grant(.checkin)]
        t.me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez",
            events: [staffEvent("ev_1", grants: grants, endsOn: CalendarDay(year: 2026, month: 12, day: 13))],
            accessRequests: [], ticketKeys: [Vectors.devKey, Vectors.rotatedKey]
        )
    }

    /// r_p como lo da el servidor con el pago pendiente: sin boletos (se emiten al confirmarse).
    static let owingWithoutTickets = RosterRegistration(
        id: "r_p", status: .pendingPayment, sessionId: nil, contactName: "Laura Méndez", phoneLast4: nil, paymentState: .pending,
        amountDueCents: 25000, attendees: [RosterAttendee(id: "a_p", name: "Laura Méndez", isActive: true)],
        tickets: [], checkins: [], credentials: []
    )

    /// r_p ya pagado, como llega en la lista al día: confirmado y con su boleto.
    static let paidWithTicket = RosterRegistration(
        id: "r_p", status: .confirmed, sessionId: nil, contactName: "Laura Méndez", phoneLast4: nil, paymentState: .paid,
        amountDueCents: 0, attendees: [RosterAttendee(id: "a_p", name: "Laura Méndez", isActive: true)],
        tickets: [RosterTicket(id: "t_p", kind: .ticket, status: .active, codeHash: Vectors.devHash, attendeeId: nil)],
        checkins: [], credentials: []
    )

    /// El cobro que contestó la API (lo anota la pantalla de cobro): sin boletos.
    static let paidAnswer = PaymentRecorded(
        registrationId: "r_p", status: .confirmed, totalCents: 25000, amountPaidCents: 25000, balanceDueCents: 0,
        payment: DoorPayment(id: "pay", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow)
    )

    @Test func afterCollectingTheListIsUpdatedAndThePeopleOfTheRegistrationEnterByHand() async throws {
        let t = ScannerViewModelTests()
        cashier(t)
        let repository = repository([Self.owingWithoutTickets])
        let rosters = OfflineRosters(store: t.lists, session: t.session, repository: repository, now: { doorNow })
        let (model, _) = t.scanner(repository, rosters: rosters)
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()
        // Con pago pendiente no tiene boletos: «Falta pagar» sale buscándolo a mano.
        await model.manual(Self.owingWithoutTickets)
        #expect(model.result?.title == "Falta pagar")
        #expect(model.result?.collectCents == 25000)
        _ = try #require(model.startCollecting())
        let stop = model.signal

        // Se cobró: la lista guardada queda pagada pero sin boletos (la respuesta del pago no los trae); la lista al día sí.
        await rosters.paid(Self.paidAnswer, eventId: "ev_1")
        await repository.setChanges([Self.paidWithTicket], serverTime: Date(timeIntervalSince1970: 1_797_000_100))
        await model.finishedCollecting(paid: true)
        #expect(await repository.rosterRequests.last?.since != nil, "Se pidió la lista al día antes de marcar")
        #expect(model.result?.kind == .choose, "Pasa a mano, por las personas del registro")
        #expect(model.result?.people.map(\.id) == ["a_p"])
        #expect(model.signal?.passes == true, "Sin sonido de «no pasa»")
        #expect(model.signal != stop)
        await model.confirm()
        #expect(model.result?.kind == .entered)
        let scan = try #require(await t.saved()?.scans.first)
        #expect(scan.registrationId == "r_p")
        #expect(scan.byHand)
    }

    @Test func ifTheListDoesNotArriveInTimeItSaysPaidAndOffersToRetry() async throws {
        let t = ScannerViewModelTests()
        cashier(t)
        let repository = repository([Self.owingWithoutTickets])
        let rosters = OfflineRosters(store: t.lists, session: t.session, repository: repository, now: { doorNow })
        let (model, _) = t.scanner(repository, rosters: rosters)
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()
        await model.manual(Self.owingWithoutTickets)
        _ = try #require(model.startCollecting())
        let stop = model.signal
        await rosters.paid(Self.paidAnswer, eventId: "ev_1")

        // La lista no llega (se cae la red justo después de cobrar).
        await repository.setFailure(AppError(.offline))
        await model.finishedCollecting(paid: true)
        #expect(model.result?.kind == .paidNotUpdated)
        #expect(model.result?.title == "Pagado")
        #expect(model.result?.tone == .caution)
        #expect(model.signal == stop, "Ni «no pasa» ni sonido de error a quien acaba de pagar")
        #expect(await t.saved()?.scans.isEmpty != false)

        // Con red: «Reintentar».
        await repository.setFailure(nil)
        await repository.setChanges([Self.paidWithTicket], serverTime: Date(timeIntervalSince1970: 1_797_000_100))
        await model.retryAdmitPaid()
        #expect(model.result?.kind == .choose)
        await model.confirm()
        #expect(model.result?.kind == .entered)
    }

    @Test func whileTheListIsUpdatedItSaysPaidAndOneCanStopWaiting() async throws {
        let t = ScannerViewModelTests()
        cashier(t)
        let roster = GatedRoster()
        let repository = repository([Self.owingWithoutTickets])
        let rosters = OfflineRosters(store: t.lists, session: t.session, repository: roster, now: { doorNow })
        let (model, _) = t.scanner(repository, rosters: rosters)
        let opening = Task { await model.open() }
        await roster.pages.requested()
        await roster.pages.answer(page([Self.owingWithoutTickets]))
        await opening.value
        model.draftPoint = "Puerta 1"
        await model.startShift()
        await model.manual(Self.owingWithoutTickets)
        _ = try #require(model.startCollecting())
        await rosters.paid(Self.paidAnswer, eventId: "ev_1")

        let finishing = Task { await model.finishedCollecting(paid: true) }
        await roster.pages.requested()
        // Mientras llega la lista: «Pagado. Actualizando la lista…», y se puede dejar de esperar.
        #expect(model.result?.kind == .paidUpdating)
        #expect(model.result?.detail == "Actualizando la lista para marcar la entrada…")
        model.stopChecking()
        await finishing.value
        #expect(model.result?.kind == .paidNotUpdated)
        await roster.pages.answer(page([]))
    }

    @Test func collectingIsOnlyOfferedWithBoxOfficeAndSignal() async {
        let t = ScannerViewModelTests()
        cashier(t, boxOffice: false)
        let (model, _) = await t.ready(repository([Self.owing]))
        await model.scanned(Vectors.dev)
        #expect(model.result?.title == "Falta pagar")
        #expect(model.result?.collectCents == nil, "Sin Taquilla")
        #expect(model.startCollecting() == nil)
        model.dismiss()

        cashier(t)
        t.online.value = false
        t.clock.now = t.clock.now.addingTimeInterval(20)
        await model.scanned(Vectors.dev)
        #expect(model.result?.collectCents == nil, "Sin red no se cobra")
    }

    @Test func closingTheCollectionWithoutPayingMarksNothing() async {
        let t = ScannerViewModelTests()
        cashier(t)
        let (model, _) = await t.ready(repository([Self.owing]))
        await model.scanned(Vectors.dev)
        _ = model.startCollecting()
        await model.finishedCollecting(paid: false)
        #expect(model.result == nil)
        #expect(await t.saved()?.scans.isEmpty != false)
    }

    @Test func aRegistrationJustSoldIsMarkedThroughTheSameQueue() async throws {
        let t = ScannerViewModelTests()
        cashier(t)
        let sold = RosterRegistration(
            id: "r_door", status: .confirmed, sessionId: nil, contactName: "Karla Ibarra", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_k", name: "Karla Ibarra", isActive: true)],
            tickets: [RosterTicket(id: "t_k", kind: .pass, status: .active, codeHash: "hash-k", attendeeId: "a_k")], checkins: [], credentials: []
        )
        // Sin turno todavía: se marca en cuanto se elige dónde se escanea.
        let (model, _) = t.scanner(repository())
        await model.admit(sold)
        await model.open()
        #expect(model.result == nil)
        model.draftPoint = "Puerta 1"
        await model.startShift()
        // Como a mano: se eligen quiénes entran (por omisión, todas) y se registra.
        #expect(model.result?.kind == .choose)
        #expect(model.selection == ["a_k"])
        await model.confirm()
        #expect(model.result?.kind == .entered)
        let scan = try #require(await t.saved()?.scans.first)
        #expect(scan.registrationId == "r_door")
        #expect(scan.attendeeIds == ["a_k"])
    }

    @Test func aRegistrationJustSoldIsMarkedOnceEvenComingBackToTheScanner() async throws {
        let t = ScannerViewModelTests()
        cashier(t)
        let sold = RosterRegistration(
            id: "r_door", status: .confirmed, sessionId: nil, contactName: "Karla Ibarra", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_k", name: "Karla Ibarra", isActive: true)],
            tickets: [RosterTicket(id: "t_k", kind: .pass, status: .active, codeHash: "hash-k", attendeeId: "a_k")], checkins: [], credentials: []
        )
        let (model, _) = t.scanner(repository())
        await model.admit(sold)
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()
        await model.confirm()
        #expect(model.result?.kind == .entered)
        let signal = model.signal
        model.dismiss()
        // Regresa del historial: la pantalla vuelve a pedir lo mismo.
        await model.admit(sold)
        await model.open()
        #expect(model.result == nil, "Una vez por venta")
        #expect(model.signal == signal, "Sin «Ya entró» ni sonido de error")
        #expect(await t.saved()?.scans.count == 1)
    }
}

/// Si algo avisó (desde cualquier hilo).
final class Notified: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var value: Bool {
        get { lock.withLock { flag } }
        set { lock.withLock { flag = newValue } }
    }
}
