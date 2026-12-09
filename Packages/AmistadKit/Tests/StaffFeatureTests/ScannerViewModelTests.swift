import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Un almacén de entradas cuyo guardado espera a la prueba (cuando se le pide), para ver qué se muestra mientras.
actor GatedScanStore: ScanStore {
    nonisolated let saves = Gate<Bool>()
    let inner = MemoryScanStore()
    private var gated = false

    func gate(_ on: Bool) { gated = on }

    func load(_ key: ScanFileKey) async -> StoredScans? { await inner.load(key) }
    func save(_ scans: StoredScans) async -> Bool {
        if gated { _ = try? await saves.wait() }
        return await inner.save(scans)
    }
    func remove(_ key: ScanFileKey) async -> Bool { await inner.remove(key) }
    func keys() async -> [ScanFileKey] { await inner.keys() }
    func setAside() async -> [SetAsideScans] { await inner.setAside() }
    func retrySetAside() async { await inner.retrySetAside() }
    func discardSetAside(owner: String) async -> Int { await inner.discardSetAside(owner: owner) }
}

/// El tope de «Revisando en el servidor…»: se acaba cuando la prueba lo dice (o al minuto, para no colgar la corrida).
actor Timeout {
    private var waiting: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var cancelled: Set<UUID> = []
    private(set) var started = 0

    /// Espera hasta que la prueba diga que se acabó el tiempo, o hasta que cancelen a quien espera (el escáner ya no
    /// lo necesita).
    func wait() async {
        let id = UUID()
        started += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelled.remove(id) != nil {
                    continuation.resume()
                } else {
                    waiting[id] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// Se acaba el tiempo de quien esté esperando.
    func expire() {
        let all = waiting.values
        waiting = [:]
        all.forEach { $0.resume() }
    }

    private func cancel(_ id: UUID) {
        if let continuation = waiting.removeValue(forKey: id) {
            continuation.resume()
        } else {
            cancelled.insert(id)
        }
    }
}

/// Cuántas veces se llamó algo.
@MainActor
final class CallCount {
    var value = 0
}

/// Si hay red, como la prueba diga.
@MainActor
final class Online {
    var value = true
}

/// La hora que cuenta para mis permisos, como la lleva la entrada de Servidores (`StaffEntryViewModel.permissionTime`):
/// una para todos los escáneres de la prueba, y nunca va hacia atrás.
@MainActor
final class SeenTime {
    private(set) var latest = Date.distantPast

    func time(_ now: Date) -> Date {
        latest = max(latest, now)
        return latest
    }
}

/// Los `clientId` en orden: 00000000-…-000000000001, …
final class IdMaker: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> UUID {
        lock.withLock {
            count += 1
            return KeyMaker.key(count)
        }
    }
}

/// El evento de las pruebas del escáner en `staffAssignments` (12 y 13 de diciembre).
func scannerAssignment(_ mode: CheckinMode, reentry: Bool = false, day: Int = 12) -> StaffAssignment {
    let rules = doorRules(mode, reentry: reentry, credentials: [.wristband], points: ["Puerta 1", "Puerta 2"])
    return StaffAssignment(
        id: "ev_1", title: LocalizedText(es: "Obra de Navidad"), startsOn: rules.startsOn, endsOn: rules.endsOn, cancelled: false,
        ticketing: .perRegistration, checkinMode: mode, reentryAllowed: reentry, credentials: rules.credentials,
        points: rules.points, grants: [], days: rules.days.filter { $0.date.day == day },
        sessions: rules.sessions.filter { CalendarDay($0.startsAt).day == day }
    )
}

@MainActor
@Suite("Servidores: escanear")
struct ScannerViewModelTests {
    let session = FakeStaffSession()
    let clock = Clock(doorNow)
    let lists = MemoryRosterStore()
    let store = GatedScanStore()
    let online = Online()
    let ids = IdMaker()
    let timeout = Timeout()
    let seen = SeenTime()
    let me: ProfileBox

    /// r_1: una persona, con el boleto `dev`. r_2: dos personas, con el boleto `k2`.
    static let registrations = [
        RosterRegistration(
            id: "r_1", status: .confirmed, sessionId: nil, contactName: "Daniel Ramírez", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_1", name: "Daniel Ramírez", isActive: true)],
            tickets: [RosterTicket(id: "t_1", kind: .ticket, status: .active, codeHash: Vectors.devHash, attendeeId: nil)],
            checkins: [], credentials: []
        ),
        RosterRegistration(
            id: "r_2", status: .confirmed, sessionId: nil, contactName: "Ana Torres", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0,
            attendees: [RosterAttendee(id: "a_2", name: "Ana Torres", isActive: true), RosterAttendee(id: "a_3", name: "Luis Torres", isActive: true)],
            tickets: [RosterTicket(id: "t_2", kind: .ticket, status: .active, codeHash: Vectors.rotatedHash, attendeeId: nil)],
            checkins: [], credentials: []
        ),
    ]

    init() {
        let event = staffEvent("ev_1", grants: [grant(.checkin)], endsOn: CalendarDay(year: 2026, month: 12, day: 13))
        me = ProfileBox(StaffProfile(
            personId: "p_1", name: "Daniel Ramírez", events: [event], accessRequests: [],
            ticketKeys: [Vectors.devKey, Vectors.rotatedKey]
        ))
    }

    func repository(
        _ mode: CheckinMode = .singleUse, reentry: Bool = false, registrations: [RosterRegistration] = Self.registrations
    ) -> FakeStaffRepository {
        FakeStaffRepository(
            assignments: [
                CalendarDay(year: 2026, month: 12, day: 12): [scannerAssignment(mode, reentry: reentry, day: 12)],
                CalendarDay(year: 2026, month: 12, day: 13): [scannerAssignment(mode, reentry: reentry, day: 13)],
            ],
            registrations: registrations
        )
    }

    func scanner(
        _ repository: FakeStaffRepository,
        uploads: (any CheckinRepository)? = nil,
        rosters: OfflineRosters? = nil,
        refreshProfile: @escaping @MainActor () async -> Bool = { true }
    ) -> (ScannerViewModel, ScanQueue) {
        let clock = clock
        let ids = ids
        let online = online
        let me = me
        let rosters = rosters ?? OfflineRosters(store: lists, session: session, repository: repository, now: { clock.now })
        let queue = ScanQueue(
            store: store, session: session, repository: uploads ?? repository, rosters: rosters, changes: ScanLog(),
            deviceId: nil, now: { clock.now }
        )
        let timeout = timeout
        let seen = seen
        let model = ScannerViewModel(
            eventId: "ev_1",
            search: RosterViewModel(eventId: "ev_1", title: "", repository: repository, rosters: rosters, session: session, profile: { me.value }),
            repository: repository,
            rosters: rosters,
            scans: queue,
            session: session,
            profile: { me.value },
            refreshProfile: refreshProfile,
            permissionTime: { seen.time(clock.now) },
            crypto: SystemTicketCrypto(),
            isOnline: { online.value },
            now: { clock.now },
            newId: { ids.next() },
            sleep: { _ in throw CancellationError() },
            checkTimeout: { await timeout.wait() }
        )
        model.isOnScreen = true
        return (model, queue)
    }

    /// Abierto y con el turno empezado en la Puerta 1.
    func ready(_ repository: FakeStaffRepository, uploads: (any CheckinRepository)? = nil) async -> (ScannerViewModel, ScanQueue) {
        let (model, queue) = scanner(repository, uploads: uploads)
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()
        return (model, queue)
    }

    func saved() async -> StoredScans? {
        await store.inner.contents(owner: "cuenta-1", eventId: "ev_1")
    }

    // MARK: - Abrir y el turno

    @Test func itOpensWithTheWholeListTheRulesAndAsksWhereIServe() async {
        // Hay una lista guardada: igual se baja completa al abrir el turno.
        await _ = lists.save(StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: [], since: doorNow, syncedAt: doorNow, ticketKeys: []
        ))
        let repository = repository()
        let (model, _) = scanner(repository)
        await model.open()
        #expect(await repository.rosterRequests.map(\.since) == [nil], "Completa, no solo lo que cambió")
        #expect(await repository.eventRequests == ["ev_1"], "Las reglas: el evento entero en una consulta (`staffEvent`)")
        #expect(await repository.assignmentRequests.isEmpty)
        #expect(model.stage == .choosingShift)
        #expect(model.pointOptions == ["Puerta 1", "Puerta 2"])
        #expect(!model.needsSession)
        #expect(!model.canStartShift, "Falta el punto")

        model.draftPoint = "Puerta 2"
        await model.startShift()
        #expect(model.stage == .scanning)
        #expect(model.shiftSummary == "Puerta 2 · Sábado 12 de diciembre")
        #expect(await saved()?.shift == ScanShift(point: "Puerta 2", sessionId: nil, day: CalendarDay(year: 2026, month: 12, day: 12)))
        #expect(await saved()?.rules?.checkinMode == .singleUse)
        #expect(model.arrivals == ScannerViewModel.Arrivals(title: "Ya entraron", entered: 0, total: 3))
    }

    @Test func withoutSignalItScansWithWhatIsSaved() async {
        let repository = repository()
        _ = await ready(repository)
        // Otro día sin red: las reglas, el turno y la lista vienen del teléfono.
        await repository.setFailure(AppError(.offline))
        online.value = false
        let (model, _) = scanner(repository)
        await model.open()
        #expect(model.stage == .scanning)
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered)
        #expect(await saved()?.pending.first?.offline == true)
    }

    @Test func withoutRulesOrListItSaysWhatIsMissing() async {
        let repository = repository()
        await repository.setFailure(AppError(.offline))
        let (model, _) = scanner(repository)
        await model.open()
        #expect(model.stage == .noRoster)
        await repository.setFailure(nil)
        await model.sync(full: true)
        #expect(model.stage == .noRules)
        #expect(model.rulesProblem == "No hay conexión. Revisa tu internet e inténtalo de nuevo.")
        await model.loadRules()
        #expect(model.stage == .choosingShift)
        #expect(model.rulesProblem == nil)
    }

    @Test func oneEntryPerSessionNeedsTheSessionOfToday() async throws {
        let (model, _) = scanner(repository(.perSession))
        await model.open()
        #expect(model.needsSession)
        #expect(model.sessionOptions.map(\.id) == ["se_6", "se_8"], "Las de hoy, sin las canceladas")
        model.draftPoint = "Puerta 1"
        #expect(!model.canStartShift)
        model.draftSession = "se_6"
        await model.startShift()
        #expect(model.stage == .scanning)
        await model.scanned(Vectors.dev)
        let scan = try #require(await saved()?.scans.first)
        #expect(scan.sessionId == "se_6")
        #expect(scan.target == CheckinTarget(sessionId: "se_6", dayId: nil))
        #expect(scan.point == "Puerta 1")
    }

    @Test func theSessionsToChooseAreTheOnesOfMyPermission() async {
        me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez",
            events: [staffEvent("ev_1", grants: [grant(.checkin, sessionId: "se_8")], endsOn: CalendarDay(year: 2026, month: 12, day: 13))],
            accessRequests: [], ticketKeys: [Vectors.devKey]
        )
        let (model, _) = scanner(repository())
        await model.open()
        #expect(model.needsSession, "Solo tengo permiso en una función: la API necesita saber cuál")
        #expect(model.sessionOptions.map(\.id) == ["se_8"])
    }

    @Test func withoutNeedingASessionTheShiftHasNone() async {
        let (model, _) = scanner(repository())
        await model.open()
        model.draftPoint = "Puerta 1"
        model.draftSession = "se_6"
        await model.startShift()
        #expect(await saved()?.shift == ScanShift(point: "Puerta 1", sessionId: nil, day: CalendarDay(year: 2026, month: 12, day: 12)))
    }

    @Test func aShiftWhosePointIsNoLongerOfTheEventIsChosenAgain() async {
        let (first, queue) = await ready(repository())
        #expect(first.stage == .scanning)
        await queue.save(shift: ScanShift(point: "Puerta 9", sessionId: nil), eventId: "ev_1")
        let (model, _) = scanner(repository())
        await model.open()
        #expect(model.stage == .choosingShift, "Los puntos del evento cambiaron")
    }

    @Test func changingTheShiftIsExplicit() async {
        let (model, _) = await ready(repository())
        model.changeShift()
        #expect(model.stage == .choosingShift)
        #expect(model.draftPoint == "Puerta 1")
        model.draftPoint = "Puerta 2"
        await model.startShift()
        #expect(await saved()?.shift?.point == "Puerta 2")
    }

    // MARK: - Un código

    @Test func aRegistrationOfOneIsMarkedRightAwayAndWrittenBeforeItSaysPass() async throws {
        let (model, _) = await ready(repository())
        online.value = false
        await store.gate(true)
        let scanning = Task { await model.scanned(Vectors.dev) }
        await store.saves.requested()
        #expect(model.result == nil, "Todavía no se escribe: no dice «pasa»")
        #expect(model.signal == nil)
        await store.saves.answer(true)
        await scanning.value
        #expect(model.result?.kind == .entered)
        #expect(model.result?.title == "Pasa")
        #expect(model.result?.tone == .pass)
        #expect(model.result?.credentials == "Primera llegada: entrega pulsera.")
        #expect(model.signal?.passes == true)
        let scan = try #require(await saved()?.scans.first)
        #expect(scan.id == KeyMaker.key(1).uuidString.lowercased())
        #expect(scan.ticketCode == Vectors.dev)
        #expect(scan.attendeeIds == ["a_1"])
        #expect(scan.scannedAt == doorNow)
        #expect(scan.offline)
        #expect(scan.people.first?.credentials == [.wristband])
        #expect(model.pendingCount == 1)
        #expect(model.arrivals?.entered == 1)
    }

    @Test func aWriteThatFailsSaysSoAndDoesNotMark() async {
        let (model, _) = await ready(repository())
        await store.inner.setFailures(save: true)
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .notSaved)
        #expect(model.result?.tone == .stop)
        #expect(model.signal?.passes == false)
        #expect(model.pendingCount == 0)
        #expect(model.arrivals?.entered == 0)
    }

    @Test func withSignalItIsUploadedRightAway() async throws {
        let repository = repository()
        let (model, _) = await ready(repository)
        online.value = true
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered)
        #expect(await repository.batches.count == 1)
        #expect(await repository.batches.first?.scans.first?.offline == false)
        #expect(model.pendingCount == 0)
    }

    @Test func theSameCodeReadSeveralTimesInARowIsOneScan() async {
        let (model, _) = await ready(repository())
        online.value = false
        await model.scanned(Vectors.dev)
        #expect(model.result?.kind == .entered)
        model.dismiss()
        // La cámara lo sigue viendo: cada lectura cuenta como la misma mientras no pasen 3 s sin leerlo.
        for _ in 0 ..< 5 {
            clock.now = clock.now.addingTimeInterval(2)
            await model.scanned(Vectors.dev)
            #expect(model.result == nil)
        }
        #expect(await saved()?.scans.count == 1)
        // Se retiró y volvió: es otro escaneo (y ya entró, en este teléfono).
        clock.now = clock.now.addingTimeInterval(4)
        await model.scanned(Vectors.dev)
        #expect(model.result?.title == "Ya entró")
        #expect(model.result?.detail == "Entró a las \(Fmt.time(doorNow)) (en este teléfono).")
        #expect(model.signal?.passes == false)
        #expect(await saved()?.scans.count == 1)
    }

    @Test func anotherCodeInBetweenIsAnotherScanAndWhileAResultShowsNothingIsRead() async {
        let (model, _) = await ready(repository())
        online.value = false
        await model.scanned(Vectors.dev)
        // Con el resultado a la vista, otro código no se lee (ni cuenta para el antirrebote).
        await model.scanned(Vectors.rotated)
        #expect(model.result?.kind == .entered)
        model.dismiss()
        await model.scanned(Vectors.rotated)
        #expect(model.result?.kind == .choose)
        model.dismiss()
        await model.scanned(Vectors.dev)
        #expect(model.result?.title == "Ya entró", "Hubo otro en medio: no es el mismo escaneo")
    }

    @Test func severalPeopleChooseWhoEnters() async throws {
        let (model, _) = await ready(repository())
        online.value = false
        await model.scanned(Vectors.rotated)
        #expect(model.result?.kind == .choose)
        #expect(model.result?.title == "Boleto válido")
        #expect(model.result?.subtitle == "Ana Torres · 2 personas · pagado")
        #expect(model.selection == ["a_2", "a_3"], "Por omisión, todas las que pueden")
        #expect(await saved()?.scans.isEmpty != false, "Nada se marca hasta elegir")
        model.selection = ["a_3"]
        // Elegir toma un momento: la entrada lleva la hora en que se escaneó.
        clock.now = doorNow.addingTimeInterval(20)
        await model.confirm()
        #expect(model.result?.kind == .entered)
        #expect(model.result?.detail == "Entrada registrada: Luis Torres. Sin señal: se sube cuando vuelva.")
        let scan = try #require(await saved()?.scans.first)
        #expect(scan.attendeeIds == ["a_3"])
        #expect(scan.contactName == "Ana Torres")
        #expect(scan.scannedAt == doorNow)

        // Después, Ana todavía puede entrar; Luis ya entró.
        model.dismiss()
        clock.now = clock.now.addingTimeInterval(11)
        await model.scanned(Vectors.rotated)
        #expect(model.selection == ["a_2"])
        #expect(model.result?.people.map(\.selectable) == [true, false])
    }

    @Test func notInTheListWithSignalTheListIsUpdatedAndCheckedAgain() async {
        let repository = repository()
        let (model, _) = await ready(repository)
        // Se registró después de bajar la lista.
        let late = RosterRegistration(
            id: "r_3", status: .confirmed, sessionId: nil, contactName: "Laura Méndez", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "a_9", name: "Laura Méndez", isActive: true)],
            tickets: [RosterTicket(id: "t_9", kind: .ticket, status: .active, codeHash: Vectors.realHash, attendeeId: nil)],
            checkins: [], credentials: []
        )
        online.value = false
        await model.scanned(Vectors.real)
        #expect(model.result?.title == "No está en la lista")
        #expect(model.result?.offersSearch == true)
        #expect(model.result?.detail == "No está en la lista guardada: puede ser de otro evento, un registro cancelado o uno nuevo. Sin señal no se puede revisar en el servidor.")
        model.dismiss()

        await repository.setChanges([late], serverTime: doorNow)
        online.value = true
        clock.now = clock.now.addingTimeInterval(11)
        await model.scanned(Vectors.real)
        #expect(await repository.rosterRequests.last?.since != nil, "Lo que cambió")
        #expect(model.result?.kind == .entered)
    }

    @Test func aKeyThisPhoneDoesNotHaveAsksForMyPermissionsAgain() async {
        let repository = repository()
        let me = me
        me.value = StaffProfile(personId: "p_1", name: "Daniel Ramírez", events: me.value!.events, accessRequests: [], ticketKeys: [Vectors.devKey])
        let refreshed = CallCount()
        let (model, _) = scanner(repository, refreshProfile: {
            refreshed.value += 1
            me.value = StaffProfile(personId: "p_1", name: "Daniel Ramírez", events: me.value!.events, accessRequests: [], ticketKeys: [Vectors.devKey, Vectors.rotatedKey])
            return true
        })
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()

        online.value = false
        await model.scanned(Vectors.rotated)
        #expect(model.result?.title == "No se puede comprobar")
        #expect(model.result?.tone == .caution)
        #expect(refreshed.value == 0)
        model.dismiss()

        online.value = true
        clock.now = clock.now.addingTimeInterval(11)
        await model.scanned(Vectors.rotated)
        #expect(refreshed.value == 1)
        #expect(model.result?.kind == .choose)
    }

    @Test func aForgedOrForeignCodeDoesNotPass() async {
        let (model, _) = await ready(repository())
        await model.scanned(Vectors.changing(Vectors.dev, part: 2, at: 3))
        #expect(model.result?.title == "Código falso")
        #expect(model.result?.tone == .stop)
        model.dismiss()
        await model.scanned("https://somosamistad.org")
        #expect(model.result?.title == "No es un boleto de Amistad")
        #expect(await saved()?.scans.isEmpty != false)
    }

    @Test func theScanTimeIsThePhoneClockNotTheTimeThatCountsForPermissions() async throws {
        // Mis permisos ya se vieron una hora más tarde (reloj movido hacia atrás): para vencer cuenta esa hora, pero
        // la entrada lleva la del teléfono tal cual.
        me.value = me.value?.confirmed(at: doorNow.addingTimeInterval(3_600))
        let (model, _) = await ready(repository())
        online.value = false
        await model.scanned(Vectors.dev)
        #expect(try #require(await saved()?.scans.first).scannedAt == doorNow)
    }

    @Test func losingThePermissionStopsScanningButNotTheUpload() async {
        let repository = repository()
        let expiring = staffEvent("ev_1", grants: [grant(.checkin, expiresAt: doorNow.addingTimeInterval(60))], endsOn: CalendarDay(year: 2026, month: 12, day: 13))
        me.value = StaffProfile(personId: "p_1", name: "Daniel Ramírez", events: [expiring], accessRequests: [], ticketKeys: [Vectors.devKey, Vectors.rotatedKey])
        let (model, queue) = await ready(repository)
        online.value = false
        await model.scanned(Vectors.dev)
        model.dismiss()
        clock.now = doorNow.addingTimeInterval(120)
        #expect(model.stage == .noPermission)
        await model.scanned(Vectors.rotated)
        #expect(model.result == nil)
        #expect(await queue.upload(eventId: "ev_1") == .done, "Lo pendiente se sigue subiendo")
        #expect(await repository.batches.count == 1)
    }

    @Test func markingByHandFromTheSearch() async throws {
        let (model, _) = await ready(repository())
        online.value = false
        await model.manual(Self.registrations[1])
        #expect(model.result?.kind == .choose)
        #expect(model.result?.title == "¿Quiénes entran?")
        await model.confirm()
        let scan = try #require(await saved()?.scans.first)
        #expect(scan.ticketCode == nil)
        #expect(scan.attendeeIds == ["a_2", "a_3"])
        #expect(ScanHistoryViewModel.row(scan).subtitle == "2 personas · \(Fmt.time(doorNow)) · Puerta 1 · a mano · sin señal")
    }

    @Test func endingTheShiftWithPendingSaysHowMany() async {
        let (model, _) = await ready(repository())
        online.value = false
        await model.scanned(Vectors.dev)
        model.dismiss()
        #expect(await model.endShift() == 1)
        #expect(model.stage == .choosingShift)
        #expect(await saved()?.shift == nil)
        #expect(await saved()?.pending.count == 1, "Terminar el turno no borra nada")
    }

    // MARK: - Paso 9a

    @Test func offlineIsWhatWasDecidedWhenScanningNotWhenConfirmingOrUploading() async throws {
        let repository = repository()
        let (model, _) = await ready(repository)
        // Escaneado con señal (se decidió con la lista al día); al elegir quiénes entran ya no hay.
        online.value = true
        await model.scanned(Vectors.rotated)
        #expect(model.result?.kind == .choose)
        model.selection = ["a_3"]
        online.value = false
        await model.confirm()
        #expect(model.result?.kind == .entered)
        #expect(try #require(await saved()?.scans.first).offline == false)

        // Al revés: escaneado sin señal y confirmado ya con señal. Se sube enseguida, y va como sin señal.
        model.dismiss()
        clock.now = clock.now.addingTimeInterval(11)
        await model.scanned(Vectors.rotated)
        #expect(model.selection == ["a_2"])
        online.value = true
        await model.confirm()
        #expect(await repository.batches.first?.scans.map(\.offline) == [false, true], "Cada una con lo que se decidió al escanear")
    }

    @Test func whenTheServerDidNotAnswerInTimeItWasDecidedWithoutSignal() {
        #expect(DoorText.Reach.offline.decidedWithoutServer)
        #expect(DoorText.Reach.timedOut.decidedWithoutServer, "Con red, pero el servidor no contestó a tiempo")
        #expect(!DoorText.Reach.checked.decidedWithoutServer)
    }

    @Test func anEntryDecidedWhenTheServerDidNotAnswerInTimeIsSavedAsWithoutSignal() async throws {
        // Q16, en el escáner: con red, un código con una llave que el teléfono no tiene se revisa en el servidor (mis
        // permisos), que no contesta a tiempo. Mientras, la llave llegó por otro lado (la entrada de Servidores volvió a
        // pedir mis permisos): pasa, y la entrada se guarda como decidida sin señal.
        let repository = repository()
        let me = me
        let events = me.value!.events
        me.value = StaffProfile(personId: "p_1", name: "Daniel Ramírez", events: events, accessRequests: [], ticketKeys: [Vectors.devKey])
        let staffMe = Gate<Bool>()
        let (model, _) = scanner(repository, refreshProfile: { (try? await staffMe.wait()) ?? false })
        await model.open()
        model.draftPoint = "Puerta 1"
        await model.startShift()

        online.value = true
        let scanning = Task { await model.scanned(Vectors.rotated) }
        await staffMe.requested()
        #expect(model.result?.kind == .checking)
        me.value = StaffProfile(
            personId: "p_1", name: "Daniel Ramírez", events: events, accessRequests: [], ticketKeys: [Vectors.devKey, Vectors.rotatedKey]
        )
        let deadline = ContinuousClock.now + .seconds(10)
        while await timeout.started == 0, ContinuousClock.now < deadline { await Task.yield() }
        await timeout.expire()
        await scanning.value
        #expect(model.result?.kind == .choose)
        #expect(online.value, "Siempre con red")
        await model.confirm()
        #expect(model.result?.kind == .entered)
        #expect(try #require(await saved()?.scans.first).offline == true, "No contestó a tiempo: se decidió sin el servidor")
        #expect(await repository.batches.first?.scans.map(\.offline) == [true], "Y así se sube")
        await staffMe.answer(false)
    }

    @Test func moreThanFiftyPeopleGoInSeveralEntriesWrittenAtOnce() async throws {
        let people = (1 ... 120).map { RosterAttendee(id: "g_\($0)", name: "Persona \($0)", isActive: true) }
        let school = RosterRegistration(
            id: "r_9", status: .confirmed, sessionId: nil, contactName: "Escuela", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: people,
            tickets: [RosterTicket(id: "t_9", kind: .ticket, status: .active, codeHash: Vectors.rotatedHash, attendeeId: nil)],
            checkins: [], credentials: []
        )
        let (model, _) = await ready(repository(registrations: [Self.registrations[0], school]))
        online.value = false
        await model.scanned(Vectors.rotated)
        #expect(model.selection.count == 120)
        await store.gate(true)
        let confirming = Task { await model.confirm() }
        await store.saves.requested()
        await store.saves.answer(true)
        await confirming.value
        #expect(model.result?.kind == .entered)
        let scans = try #require(await saved()?.scans)
        #expect(scans.map(\.attendeeIds.count) == [50, 50, 20], "La API acepta hasta 50 personas por escaneo")
        #expect(scans.flatMap(\.attendeeIds) == people.map(\.id))
        #expect(Set(scans.map(\.id)).count == 3)
        #expect(scans.allSatisfy { $0.ticketCode == Vectors.rotated && $0.scannedAt == doorNow && $0.registrationId == "r_9" })
        #expect(model.arrivals?.entered == 120)
    }
}
