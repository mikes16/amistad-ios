import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Subir entradas con respuestas que suelta la prueba; anota cada lote (su llave, sus entradas y el teléfono).
final class GatedCheckins: CheckinRepository, Sendable {
    let batches = Gate<[CheckinOutcome]>()
    let log = BatchLog()
    /// La hora del servidor que trae cada respuesta.
    let serverTime: Date?

    init(serverTime: Date? = nil) {
        self.serverTime = serverTime
    }

    func submitCheckins(eventId: String, deviceId: String?, scans: [DoorScan], idempotencyKey: UUID) async throws -> CheckinBatch {
        await log.add(BatchLog.Batch(eventId: eventId, key: idempotencyKey, ids: scans.map(\.id), deviceId: deviceId, offline: scans.map(\.offline)))
        return CheckinBatch(outcomes: try await batches.wait(), serverTime: serverTime)
    }
}

/// Las horas del servidor que anotó la cola, con las del teléfono al mandar el lote y al recibir la respuesta.
@MainActor
final class ServerTimes {
    var times: [(Date, Duration, Date)] = []
}

actor BatchLog {
    struct Batch: Equatable {
        let eventId: String
        let key: UUID
        let ids: [String]
        let deviceId: String?
        /// Lo que se mandó en `offline` de cada entrada.
        var offline: [Bool] = []
    }

    private(set) var batches: [Batch] = []

    func add(_ batch: Batch) { batches.append(batch) }
}

/// Subir entradas que siempre contesta lo mismo, sin esperar a la prueba: `outcomes` (o `duplicate`, o un error). Anota
/// las llaves.
actor ScriptedCheckins: CheckinRepository {
    private let answer: [CheckinOutcome]?
    private let duplicate: Bool
    private let error: (any Error)?
    private(set) var keys: [UUID] = []

    init(_ answer: [CheckinOutcome]?, duplicate: Bool = false, error: (any Error)? = nil) {
        self.answer = answer
        self.duplicate = duplicate
        self.error = error
    }

    func submitCheckins(eventId: String, deviceId: String?, scans: [DoorScan], idempotencyKey: UUID) async throws -> CheckinBatch {
        keys.append(idempotencyKey)
        if let error { throw error }
        if duplicate {
            return CheckinBatch(outcomes: outcomes(scans, .duplicate, first: doorNow.addingTimeInterval(-60), by: "Laura Méndez"), serverTime: nil)
        }
        return CheckinBatch(outcomes: answer ?? outcomes(scans), serverTime: nil)
    }
}

/// Subir entradas que siempre falla con el mismo error.
struct FailingCheckins: CheckinRepository {
    let error: any Error & Sendable

    init(_ error: any Error & Sendable) { self.error = error }

    func submitCheckins(eventId: String, deviceId: String?, scans: [DoorScan], idempotencyKey: UUID) async throws -> CheckinBatch {
        throw error
    }
}

/// Llaves de lote fijas, en orden: 00000000-0000-0000-0000-000000000001, …02…
final class KeyMaker: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> UUID {
        lock.withLock {
            count += 1
            return Self.key(count)
        }
    }

    static func key(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }
}

/// Una entrada marcada de prueba (el `clientId` es `scan-<n>`), de las personas que se digan.
func doorScan(_ n: Int, people: [String]? = nil, eventId: String = "ev_1", at: Date = doorNow, offline: Bool = true) -> DoorScan {
    DoorScan(
        id: "scan-\(n)", eventId: eventId, ticketCode: Vectors.dev,
        people: (people ?? ["a\(n)"]).map { DoorScan.Person(id: $0, name: "Persona \($0)", credentials: []) },
        scannedAt: at, point: "Puerta 1", sessionId: nil, offline: offline,
        registrationId: "r_\(n)", contactName: "Registro \(n)", target: CheckinTarget(sessionId: nil, dayId: nil),
        scannedBy: "Daniel Ramírez"
    )
}

/// Lo que contesta la API a unas entradas: `result` para cada persona.
func outcomes(
    _ scans: [DoorScan],
    _ result: CheckinOutcome.Result = .accepted,
    first: Date? = nil,
    by: String? = nil,
    replaced: Bool = false,
    adjusted: Bool = false
) -> [CheckinOutcome] {
    scans.flatMap { scan in
        scan.attendeeIds.map {
            CheckinOutcome(
                clientId: scan.id, attendeeId: $0, result: result, checkinId: "ci_\($0)", message: result == .accepted ? "Entrada registrada." : "No.",
                firstScannedAt: first, firstScannedBy: by, replacedLaterScan: replaced, scannedAtAdjusted: adjusted
            )
        }
    }
}

@MainActor
@Suite("Servidores: la cola de entradas")
struct ScanQueueTests {
    let session = FakeStaffSession()
    let store = MemoryScanStore()
    let keys = KeyMaker()
    let clock = Clock(doorNow)
    /// Un reloj que no cambia con la hora del teléfono, que mueve la prueba.
    let ticks = Clock(doorNow)

    func queue(_ repository: any CheckinRepository, rosters: OfflineRosters? = nil, store: (any ScanStore)? = nil) -> ScanQueue {
        let keys = keys
        let clock = clock
        let ticks = ticks
        return ScanQueue(
            store: store ?? self.store, session: session, repository: repository, rosters: rosters, changes: ScanLog(),
            deviceId: "telefono-1", now: { clock.now }, elapsed: { .seconds(ticks.now.timeIntervalSince(doorNow)) },
            newKey: { keys.next() }
        )
    }

    // MARK: - Primero en el teléfono

    @Test func anEntryIsWrittenBeforeItCountsAndSurvivesReopening() async {
        let first = queue(FakeStaffRepository())
        #expect(await first.record(doorScan(1)))
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans == [doorScan(1)])
        #expect(first.pendingCount(eventId: "ev_1") == 1)

        // La app se cierra y se vuelve a abrir.
        let reopened = queue(FakeStaffRepository())
        #expect(await reopened.scans(eventId: "ev_1") == [doorScan(1)])
        #expect(reopened.pendingCount(eventId: "ev_1") == 1)
        #expect(await reopened.marked(eventId: "ev_1").map(\.attendeeId) == ["a1"])
    }

    @Test func aWriteThatFailsDoesNotMarkTheEntry() async {
        let queue = queue(FakeStaffRepository())
        #expect(await queue.record(doorScan(1)))
        await store.setFailures(save: true)
        #expect(await queue.record(doorScan(2)) == false)
        #expect(await queue.scans(eventId: "ev_1") == [doorScan(1)], "Lo que no se escribió no queda ni en memoria")
        #expect(await queue.marked(eventId: "ev_1").map(\.attendeeId) == ["a1"])
        await store.setFailures(save: false)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans == [doorScan(1)])
    }

    // MARK: - Subir

    @Test func inBatchesOfAHundredInOrderWithTheirKeysAndThisPhone() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        let all = (1 ... 250).map { doorScan($0) }
        for scan in all { #expect(await queue.record(scan)) }

        let upload = Task { await queue.upload(eventId: "ev_1") }
        for count in [100, 100, 50] {
            await repository.batches.requested()
            let batch = try #require(await repository.log.batches.last)
            #expect(batch.ids.count == count)
            await repository.batches.answer(outcomes(all.filter { batch.ids.contains($0.id) }))
        }
        #expect(await upload.value == .done)
        let batches = await repository.log.batches
        #expect(batches.flatMap(\.ids) == all.map(\.id), "En el orden en que se marcaron")
        #expect(batches.map(\.key) == [KeyMaker.key(1), KeyMaker.key(2), KeyMaker.key(3)])
        #expect(batches.allSatisfy { $0.deviceId == "telefono-1" && $0.eventId == "ev_1" })
        #expect(queue.pendingCount(eventId: "ev_1") == 0)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.batch == nil)
    }

    @Test func aBatchWithoutAnswerIsSentAgainTheSameWithTheSameKey() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.record(doorScan(2)))

        let first = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        // La llave se guardó antes de salir el lote.
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.batch == PendingBatch(key: KeyMaker.key(1), scanIds: ["scan-1", "scan-2"]))
        // Se acaba el tiempo: la respuesta se perdió (a lo mejor la API sí lo guardó).
        await repository.batches.fail(URLError(.timedOut))
        #expect(await first.value == .offline)
        #expect(queue.pendingCount(eventId: "ev_1") == 2)

        // Mientras tanto se marcó otra; y la app se cerró y se volvió a abrir.
        #expect(await queue.record(doorScan(3)))
        let reopened = self.queue(repository)
        let again = Task { await reopened.upload(eventId: "ev_1") }
        await repository.batches.requested()
        let resent = try #require(await repository.log.batches.last)
        #expect(resent.key == KeyMaker.key(1))
        #expect(resent.ids == ["scan-1", "scan-2"], "El mismo lote, igual")
        await repository.batches.answer(outcomes([doorScan(1), doorScan(2)]))
        // Luego, la nueva en otro lote, con otra llave.
        await repository.batches.requested()
        let next = try #require(await repository.log.batches.last)
        #expect(next.key == KeyMaker.key(2))
        #expect(next.ids == ["scan-3"])
        await repository.batches.answer(outcomes([doorScan(3)]))
        #expect(await again.value == .done)
    }

    @Test func aFailureHalfwayLosesNothing() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        let all = (1 ... 150).map { doorScan($0) }
        for scan in all { #expect(await queue.record(scan)) }

        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.answer(outcomes(Array(all.prefix(100))))
        await repository.batches.requested()
        await repository.batches.fail(URLError(.notConnectedToInternet))
        #expect(await upload.value == .offline)
        #expect(queue.pendingCount(eventId: "ev_1") == 50)
        let saved = try #require(await store.contents(owner: "cuenta-1", eventId: "ev_1"))
        #expect(saved.scans.count == 150)
        #expect(saved.pending.map(\.id) == all.suffix(50).map(\.id))
        #expect(saved.batch?.key == KeyMaker.key(2))
    }

    @Test func oneBatchAtATimeAndWhoAsksMeanwhileWaitsForTheLast() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let first = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        #expect(await queue.record(doorScan(2)))
        let second = Task { await queue.upload(eventId: "ev_1") }
        await settle()
        #expect(await repository.log.batches.count == 1, "Nunca dos lotes del mismo evento a la vez")
        await repository.batches.answer(outcomes([doorScan(1)]))
        await repository.batches.requested()
        #expect(await repository.log.batches.last?.ids == ["scan-2"])
        await repository.batches.answer(outcomes([doorScan(2)]))
        #expect(await first.value == .done)
        #expect(await second.value == .done)
        #expect(await repository.log.batches.count == 2)
    }

    @Test func whatTheServerAnswersCorrectsTheHistoryAndTheList() async throws {
        let repository = GatedCheckins()
        let roster = doorRoster([doorRegistration("r_1", people: 2)])
        let lists = MemoryRosterStore([roster])
        let rosters = OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        let queue = queue(repository, rosters: rosters)
        let scan = doorScan(1, people: ["r_1_a0", "r_1_a1"])
        #expect(await queue.record(scan))

        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        let first = doorNow.addingTimeInterval(-900)
        // Ana ya había entrado por otro teléfono; Luis entra ahora.
        await repository.batches.answer([
            CheckinOutcome(clientId: "scan-1", attendeeId: "r_1_a0", result: .duplicate, checkinId: "ci_other", message: "Ya entró.",
                           firstScannedAt: first, firstScannedBy: "Laura Méndez", replacedLaterScan: false, scannedAtAdjusted: false),
            CheckinOutcome(clientId: "scan-1", attendeeId: "r_1_a1", result: .accepted, checkinId: "ci_new", message: "Entrada registrada.",
                           firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: false, scannedAtAdjusted: false),
        ])
        #expect(await upload.value == .done)

        let answered = try #require(await queue.scans(eventId: "ev_1").first)
        #expect(answered.counted.map(\.id) == ["r_1_a1"], "Solo cuenta la que registró la API")
        #expect(await queue.marked(eventId: "ev_1").map(\.attendeeId) == ["r_1_a1"])
        let row = ScanHistoryViewModel.row(answered)
        #expect(row.state == .corrected)
        #expect(row.detail == "Persona r_1_a0: ya había entrado a las \(Fmt.time(first)), con Laura Méndez.")

        // En la lista guardada: la entrada de la otra (con quién y cuándo) y la nueva.
        let saved = try #require(await lists.load(eventId: "ev_1"))
        let checkins = saved.registrations[0].checkins
        #expect(checkins.map(\.id) == ["ci_other", "ci_new"])
        #expect(checkins[0].scannedBy == "Laura Méndez")
        #expect(checkins[0].scannedAt == first)
        #expect(checkins[1].scannedAt == scan.scannedAt)
        #expect(checkins[1].scannedBy == "Daniel Ramírez")
        #expect(saved.since == roster.since, "No cambia desde cuándo pedir cambios")
    }

    @Test func whatLeavesTheListOrAFullDownloadNeverTouchesTheQueue() async throws {
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1"), doorRegistration("r_2")])])
        let removal = RosterRemoval(registrationId: "r_1", reason: .cancelled, sessionId: nil, tickets: [])
        let pages = ScriptedRoster([
            .success(RosterPage(registrations: [], endCursor: nil, hasNextPage: false, serverTime: doorNow, removed: [removal], fullSyncRequired: false)),
            .success(RosterPage(registrations: [], endCursor: nil, hasNextPage: false, serverTime: doorNow, removed: [], fullSyncRequired: true)),
            .success(RosterPage(registrations: [doorRegistration("r_2")], endCursor: nil, hasNextPage: false, serverTime: doorNow)),
        ])
        let rosters = OfflineRosters(store: lists, session: session, repository: pages, now: { doorNow })
        let queue = queue(GatedCheckins(), rosters: rosters)
        #expect(await queue.record(doorScan(1, people: ["r_1_a0"])))
        #expect(await queue.record(doorScan(2, people: ["r_2_a0"])))
        // r_1 sale de la lista (se canceló) y luego la API pide bajarla completa: se descarta y se baja.
        let removed = try #require(await rosters.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(removed.registrations.map(\.id) == ["r_2"])
        let whole = try #require(await rosters.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(whole.registrations.map(\.id) == ["r_2"])
        #expect(pages.sinces == [doorNow, doorNow, nil])
        // La cola es otra cosa: las dos entradas siguen ahí, pendientes de subir, en el teléfono.
        let scans = await queue.scans(eventId: "ev_1")
        #expect(scans.map(\.id) == ["scan-1", "scan-2"])
        #expect(scans.allSatisfy { $0.answer == nil })
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.count == 2)
    }

    @Test func aDuplicateAgainstALaterEntryKeepsThatOneAndSaysSo() async throws {
        // Desde el 9c la API ya no reemplaza una entrada posterior si mi Entrada se dio después de la hora de esta:
        // contesta `duplicate` con la otra, que es más tarde.
        let repository = GatedCheckins()
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1")])])
        let queue = queue(repository, rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()))
        #expect(await queue.record(doorScan(1, people: ["r_1_a0"])))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        let later = doorNow.addingTimeInterval(600)
        await repository.batches.answer([
            CheckinOutcome(clientId: "scan-1", attendeeId: "r_1_a0", result: .duplicate, checkinId: "ci_other", message: "Ya entró.",
                           firstScannedAt: later, firstScannedBy: "Laura Méndez", replacedLaterScan: false, scannedAtAdjusted: false),
        ])
        #expect(await upload.value == .done)
        let answered = try #require(await queue.scans(eventId: "ev_1").first)
        #expect(answered.counted.isEmpty)
        let row = ScanHistoryViewModel.row(answered)
        #expect(row.state == .corrected)
        #expect(row.detail == "Ya tenía otra entrada registrada a las \(Fmt.time(later)), con Laura Méndez; se queda esa.")
    }

    @Test func twoPhonesWithoutSignalTheEarliestWins() async throws {
        // Dos teléfonos marcan a la misma persona sin señal: el de las 6:50 y el de las 7:00.
        let early = doorScan(1, people: ["r_1_a0"], at: doorNow.addingTimeInterval(-600))
        let late = doorScan(2, people: ["r_1_a0"], at: doorNow)
        let phoneA = queue(GatedCheckins(), store: MemoryScanStore())
        let serverB = GatedCheckins()
        let phoneB = queue(serverB, store: MemoryScanStore())
        #expect(await phoneA.record(late))
        #expect(await phoneB.record(early))

        // El de las 7:00 sube primero (`accepted`); el de las 6:50 llega después y gana (`replacedLaterScan`).
        let upload = Task { await phoneB.upload(eventId: "ev_1") }
        await serverB.batches.requested()
        await serverB.batches.answer(outcomes([early], replaced: true))
        #expect(await upload.value == .done)
        let row = ScanHistoryViewModel.row(try #require(await phoneB.scans(eventId: "ev_1").first))
        #expect(row.state == .warning)
        #expect(row.detail == "Este boleto también se escaneó en otro teléfono, más tarde; vale esta entrada.")

        // El de las 7:00 vuelve a subir la suya (no supo la respuesta): ahora la API dice que ya había entrado.
        let serverA = GatedCheckins()
        let phoneAAgain = queue(serverA, store: MemoryScanStore([StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [late])]))
        let second = Task { await phoneAAgain.upload(eventId: "ev_1") }
        await serverA.batches.requested()
        await serverA.batches.answer(outcomes([late], .duplicate, first: early.scannedAt, by: "Ana Torres"))
        #expect(await second.value == .done)
        let loser = ScanHistoryViewModel.row(try #require(await phoneAAgain.scans(eventId: "ev_1").first))
        #expect(loser.state == .corrected)
        #expect(loser.detail == "Ya había entrado a las \(Fmt.time(early.scannedAt)), con Ana Torres.")
    }

    @Test func aClockOutOfRangeIsShownAsAWarning() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(1)], adjusted: true))
        #expect(await upload.value == .done)
        let row = ScanHistoryViewModel.row(try #require(await queue.scans(eventId: "ev_1").first))
        #expect(row.state == .warning)
        #expect(row.detail == "El reloj del teléfono estaba mal puesto: se usó la hora del servidor.")
    }

    @Test func aBatchRefusedForPermissionIsHeldNotLost() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        for n in 1 ... 3 { #expect(await queue.record(doorScan(n))) }
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        // Venció el permiso antes de subir: la API rechaza el lote entero.
        await repository.batches.fail(AppError(.failed, code: "permission_denied"))
        #expect(await upload.value == .done)
        let scans = await queue.scans(eventId: "ev_1")
        #expect(scans.count == 3, "Nunca se borra en silencio")
        #expect(scans.allSatisfy { $0.answer == .held(.permission, ScanQueue.permissionHeld) })
        #expect(scans.allSatisfy { $0.ticketCode == Vectors.dev }, "Retenida guarda su código: hace falta para volver a mandarla")
        #expect(queue.pendingCount(eventId: "ev_1") == 3, "Cuenta como pendiente en todos los avisos")
        #expect(queue.pendingTotal == 3)
        #expect(queue.heldCount(eventId: "ev_1") == 3)
        #expect(await queue.marked(eventId: "ev_1").count == 3, "Ya pasaron: la puerta lo sabe")
        let row = ScanHistoryViewModel.row(scans[0])
        #expect(row.state == .held)
        #expect(row.detail == "Tu permiso de Entrada ya no está vigente (venció, se quitó o no alcanza este evento). Pide a Coordinación que te lo dé y se suben solas.")

        // El ciclo de cada 2 minutos no martilla un rechazo.
        await queue.uploadAll()
        #expect(await repository.log.batches.count == 1)

        // Llega una respuesta de `staffMe` sin Entrada en el evento: se manda una vez, en un lote nuevo (la API acepta
        // lo marcado con un permiso que terminó hace menos de 72 h). Si lo vuelve a rechazar, sigue retenido.
        let without = profile([staffEvent("ev_1", grants: [grant(.totals)])])
        let once = Task { await queue.permissionsAnswered(without, at: doorNow) }
        await repository.batches.requested()
        let graced = try #require(await repository.log.batches.last)
        #expect(graced.ids == ["scan-1", "scan-2", "scan-3"])
        #expect(graced.key == KeyMaker.key(2))
        await repository.batches.fail(AppError(.failed, code: "permission_denied"))
        await once.value
        #expect(queue.heldCount(eventId: "ev_1") == 3)
        #expect(await queue.scans(eventId: "ev_1").allSatisfy(\.retriedWithoutEntry))
        // Otra respuesta sin Entrada: ya no se martilla.
        await queue.permissionsAnswered(without, at: doorNow)
        #expect(await repository.log.batches.count == 2)

        // Coordinación le devuelve el permiso: `staffMe` lo trae y se sube sola, con otra llave.
        let with = profile([staffEvent("ev_1", grants: [grant(.checkin)])])
        let answered = Task { await queue.permissionsAnswered(with, at: doorNow) }
        await repository.batches.requested()
        let retry = try #require(await repository.log.batches.last)
        #expect(retry.ids == ["scan-1", "scan-2", "scan-3"])
        #expect(retry.key == KeyMaker.key(3))
        await repository.batches.answer(outcomes((1 ... 3).map { doorScan($0) }))
        await answered.value
        #expect(queue.pendingCount(eventId: "ev_1") == 0)
        #expect(await queue.scans(eventId: "ev_1").allSatisfy { !$0.isUnsent })
    }

    @Test func whatIsHeldSurvivesSigningOutAndTheDayAndIsOnlyDiscardedByHand() async throws {
        let queue = queue(FailingCheckins(AppError(.failed, code: "permission_denied")))
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        // Un día y medio después, y con la sesión cerrada.
        clock.now = doorNow.addingTimeInterval(36 * 3_600)
        session.isSignedIn = false
        await queue.sessionChanged()
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.map(\.id) == ["scan-1"])
        let cold = self.queue(FakeStaffRepository())
        await cold.launched(protectedDataAvailable: true)
        session.isSignedIn = true
        #expect(await cold.scans(eventId: "ev_1").map(\.id) == ["scan-1"], "Lo retenido nunca se poda solo")
        #expect(await cold.discardHeld(eventId: "ev_1") == 1)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.isEmpty == true)
    }

    @Test func uploadNowSendsWhatIsHeldAgain() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let first = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.fail(StaffRejected(message: "Fecha inválida."))
        #expect(await first.value == .done)
        #expect(await queue.scans(eventId: "ev_1").first?.answer == .held(.rejected, "Fecha inválida."))
        // Una respuesta de `staffMe` no vuelve a mandar lo rechazado por sus datos.
        await queue.permissionsAnswered(profile([staffEvent("ev_1", grants: [grant(.checkin)])]), at: doorNow)
        #expect(await repository.log.batches.count == 1)
        // «Subir ahora» sí.
        let again = Task { await queue.upload(eventId: "ev_1", retryingHeld: true) }
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(1)]))
        #expect(await again.value == .done)
        #expect(queue.pendingCount(eventId: "ev_1") == 0)
    }

    @Test func aBatchWithInvalidDataIsSentOneByOneAndOnlyTheInvalidOneIsHeld() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        for n in 1 ... 3 { #expect(await queue.record(doorScan(n))) }
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.fail(StaffRejected(message: "Id inválido."))
        // De una en una, cada una con su lote y su llave.
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(1)]))
        await repository.batches.requested()
        await repository.batches.fail(StaffRejected(message: "Id inválido."))
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(3)]))
        #expect(await upload.value == .done)
        let batches = await repository.log.batches
        #expect(batches.map(\.ids) == [["scan-1", "scan-2", "scan-3"], ["scan-1"], ["scan-2"], ["scan-3"]])
        #expect(Set(batches.map(\.key)).count == 4)
        let scans = await queue.scans(eventId: "ev_1")
        #expect(scans.map { $0.isHeld } == [false, true, false])
        #expect(scans[1].answer == .held(.rejected, "Id inválido."))
    }

    @Test func aBatchAnsweredWithoutResultsIsNotAnAnswer() async throws {
        let repository = ScriptedCheckins([])
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .failed(AppError(.failed, code: "invalid_answer")))
        #expect(await repository.keys == [KeyMaker.key(1)], "Un intento por vez")
        // Enseguida no se vuelve a mandar (se espera más cada vez)…
        #expect(await queue.upload(eventId: "ev_1") == .failed(AppError(.failed, code: "invalid_answer")))
        #expect(await repository.keys.count == 1)
        // …pasado el tiempo, el mismo lote con su llave.
        clock.now = doorNow.addingTimeInterval(61)
        _ = await queue.upload(eventId: "ev_1")
        #expect(await repository.keys == [KeyMaker.key(1), KeyMaker.key(1)])
        // La segunda vez espera dos minutos.
        clock.now = doorNow.addingTimeInterval(61 + 100)
        _ = await queue.upload(eventId: "ev_1")
        #expect(await repository.keys.count == 2)
        // «Subir ahora» no espera.
        _ = await queue.upload(eventId: "ev_1", retryingHeld: true)
        #expect(await repository.keys.count == 3)
        #expect(queue.pendingCount(eventId: "ev_1") == 1)
        #expect(ScanQueue.invalidAnswerWait(after: 1) == 60)
        #expect(ScanQueue.invalidAnswerWait(after: 3) == 240)
        #expect(ScanQueue.invalidAnswerWait(after: 10) == 1_800)
    }

    @Test func aDuplicateOrAHeldEntryUploadedADayLaterStaysADayFromTheAnswer() async throws {
        for repository in [ScriptedCheckins(nil, duplicate: true), ScriptedCheckins(nil, error: AppError(.failed, code: "permission_denied"))] {
            let store = MemoryScanStore()
            let queue = queue(repository, store: store)
            clock.now = doorNow
            #expect(await queue.record(doorScan(1)))
            clock.now = doorNow.addingTimeInterval(25 * 3_600)
            _ = await queue.upload(eventId: "ev_1")
            #expect(await queue.scans(eventId: "ev_1").count == 1, "La respuesta se ve aunque el escaneo sea de ayer")
            clock.now = doorNow.addingTimeInterval(50 * 3_600)
            let later = self.queue(repository, store: store)
            let left = await later.scans(eventId: "ev_1")
            #expect(left.count == (left.first?.isHeld == true ? 1 : 0), "Lo contestado, 24 h desde la respuesta; lo retenido, siempre")
        }
    }

    @Test func ifTheAccountChangesWhileTheBatchKeyIsWrittenTheBatchDoesNotGoOut() async throws {
        let store = GatedScanStore()
        let repository = ScriptedCheckins(nil, error: AppError(.failed, code: "permission_denied"))
        let queue = queue(repository, store: store)
        #expect(await queue.record(doorScan(1)))
        await store.gate(true)
        let uploading = Task { await queue.upload(eventId: "ev_1") }
        await store.saves.requested()
        session.switchAccount()
        await store.saves.answer(true)
        await store.gate(false)
        #expect(await uploading.value == .sessionEnded)
        #expect(await repository.keys.isEmpty, "El lote de la primera cuenta no sale con la sesión de la segunda")
        #expect(await store.inner.contents(owner: "cuenta-1", eventId: "ev_1")?.pending.count == 1)
    }

    @Test func aRejectionThatArrivesAfterTheAccountChangedDeletesNothing() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        session.switchAccount()
        await repository.batches.fail(AppError(.failed, code: "permission_denied"))
        _ = await upload.value
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.map(\.isHeld) == [true], "Retenida para su cuenta")
    }

    @Test func onceAnsweredTheCodeIsNotKept() async throws {
        let queue = queue(FakeStaffRepository())
        #expect(await queue.record(doorScan(1)))
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.first?.ticketCode == Vectors.dev)
        #expect(await queue.upload(eventId: "ev_1") == .done)
        let saved = try #require(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.first)
        #expect(saved.ticketCode == nil, "Es una credencial: en cuanto el servidor contesta, no se guarda")
        #expect(!saved.byHand, "Sigue diciendo que se escaneó")
        #expect(saved.answeredAt == doorNow)
    }

    @Test func entriesInAFileThatCouldNotBeReadCountAsPending() async {
        await store.setAside([
            SetAsideScans(key: ScanFileKey(owner: "cuenta-1", eventId: "ev_9"), entries: 2),
            SetAsideScans(key: ScanFileKey(owner: "cuenta-7", eventId: "ev_9"), entries: 1),
            SetAsideScans(key: nil, entries: 1),
        ])
        let queue = queue(FakeStaffRepository())
        await queue.launched(protectedDataAvailable: true)
        #expect(await store.retriedAside == 1, "Al arrancar se vuelven a intentar leer")
        await queue.refreshCounts()
        #expect(queue.pendingTotal == 2)
        #expect(queue.othersPending == 2)
        #expect(queue.hasSetAside)
        #expect(ScanText.unsentBeforeSignOut(0, setAside: true) == ScanText.setAside)
        #expect(ScanText.unsentBeforeSignOut(2, setAside: true)?.hasSuffix(ScanText.setAside) == true)
    }

    @Test func whatCouldNotBeReadIsDiscardedByHandWithTheSameConfirmation() async {
        await store.setAside([
            SetAsideScans(key: ScanFileKey(owner: "cuenta-1", eventId: "ev_9"), entries: 2),
            SetAsideScans(key: ScanFileKey(owner: "cuenta-7", eventId: "ev_9"), entries: 1),
        ])
        let queue = queue(FakeStaffRepository())
        await queue.refreshCounts()
        let history = ScanHistoryViewModel(eventId: "ev_1", scans: queue, session: session, isOnline: { true })
        #expect(history.setAsideCount == 2)
        #expect(history.discardSetAsideQuestion == "Se borran de este teléfono unas 2 entradas de una versión anterior que no se pudieron leer: la API no las registró y ya no se suben.")
        await history.discardSetAside()
        #expect(history.setAsideCount == 0)
        #expect(history.discardSetAsideQuestion == nil)
        #expect(queue.pendingTotal == 0)
        #expect(queue.othersPending == 1, "Lo de otra cuenta se queda")
    }

    @Test func aFailureThatIsNotAnAnswerKeepsTheBatch() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        for (error, status) in [
            (AppError(.failed, code: "internal_error"), ScanQueue.UploadStatus.failed(AppError(.failed, code: "internal_error"))),
            (AppError(.failed, code: "idempotency_in_progress"), .failed(AppError(.failed, code: "idempotency_in_progress"))),
            (AppError(.maintenance, code: "maintenance"), .offline),
            (AppError(.sessionUnverified), .offline),
            (AppError(.unauthenticated, code: "unauthenticated"), .sessionEnded),
        ] {
            let upload = Task { await queue.upload(eventId: "ev_1") }
            await repository.batches.requested()
            await repository.batches.fail(error)
            #expect(await upload.value == status, "\(error)")
            #expect(queue.pendingCount(eventId: "ev_1") == 1)
        }
        #expect(Set(await repository.log.batches.map(\.key)) == [KeyMaker.key(1)], "Siempre el mismo lote")
    }

    @Test func aKeyAlreadyUsedWithAnotherBatchGetsANewOne() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.fail(AppError(.failed, code: "idempotency_conflict"))
        await repository.batches.requested()
        #expect(await repository.log.batches.map(\.key) == [KeyMaker.key(1), KeyMaker.key(2)])
        await repository.batches.answer(outcomes([doorScan(1)]))
        #expect(await upload.value == .done)
    }

    // MARK: - Dueño y sesión

    @Test func onlyItsAccountSeesAndUploadsItsEntries() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))

        // Entra otra cuenta: no las ve ni las sube; solo sabe cuántas hay.
        session.switchAccount()
        await queue.sessionChanged()
        #expect(await queue.scans(eventId: "ev_1").isEmpty)
        #expect(await queue.upload(eventId: "ev_1") == .nothing)
        await queue.refreshCounts()
        #expect(queue.othersPending == 1)
        #expect(queue.pendingTotal == 0)
        #expect(await repository.log.batches.isEmpty)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.pending == [doorScan(1)])

        // Vuelve la primera: se suben con su sesión.
        session.isSignedIn = false
        session.account = "cuenta-1"
        session.isSignedIn = true
        await queue.sessionChanged()
        await queue.refreshCounts()
        #expect(queue.othersPending == 0)
        #expect(queue.pendingTotal == 1)
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        #expect(await repository.log.batches.first?.ids == ["scan-1"])
        await repository.batches.answer(outcomes([doorScan(1)]))
        #expect(await upload.value == .done)
    }

    @Test func anAnswerThatArrivesAfterTheSessionChangedIsKeptForItsAccount() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        session.switchAccount()
        await repository.batches.answer(outcomes([doorScan(1)]))
        _ = await upload.value
        let saved = try #require(await store.contents(owner: "cuenta-1", eventId: "ev_1"))
        #expect(saved.pending.isEmpty, "La respuesta es de la cuenta que la subió: se anota en su archivo")
        #expect(saved.scans.isEmpty, "Y como su sesión ya terminó, lo contestado no se queda (trae nombres)")
        #expect(await store.contents(owner: session.account, eventId: "ev_1") == nil)
    }

    @Test func ifTheAccountChangesMidUploadTheNextBatchIsNotSentWithTheOther() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        let all = (1 ... 150).map { doorScan($0) }
        for scan in all { #expect(await queue.record(scan)) }
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        session.switchAccount()
        await repository.batches.answer(outcomes(Array(all.prefix(100))))
        #expect(await upload.value == .sessionEnded)
        #expect(await repository.log.batches.count == 1, "Las de una cuenta nunca salen con la sesión de otra")
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.pending.count == 50)
    }

    @Test func signingOutKeepsWhatIsPendingAndDropsWhatWasAnswered() async throws {
        let queue = queue(FakeStaffRepository())
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        #expect(await queue.record(doorScan(2)))

        session.isSignedIn = false
        await queue.sessionChanged()
        let saved = try #require(await store.contents(owner: "cuenta-1", eventId: "ev_1"))
        #expect(saved.scans.map(\.id) == ["scan-2"], "Lo que ya tiene respuesta trae nombres: se borra")

        // Arrancar sin sesión tampoco lo borra.
        let cold = self.queue(FakeStaffRepository())
        await cold.launched(protectedDataAvailable: true)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.map(\.id) == ["scan-2"])

        // Ya respondido todo y sin sesión, el archivo se quita.
        session.isSignedIn = true
        let back = self.queue(FakeStaffRepository())
        #expect(await back.upload(eventId: "ev_1") == .done)
        session.isSignedIn = false
        await back.sessionChanged()
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == nil)
    }

    @Test func beforeTheFirstUnlockNothingIsTouched() async {
        #expect(await queue(FakeStaffRepository()).record(doorScan(1)))
        #expect(await queue(FakeStaffRepository()).upload(eventId: "ev_1") == .done)
        session.isSignedIn = false
        let cold = queue(FakeStaffRepository())
        await cold.launched(protectedDataAvailable: false)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1")?.scans.count == 1)
    }

    @Test func theAnsweredHistoryLastsADay() async {
        let queue = queue(FakeStaffRepository())
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        #expect(await queue.record(doorScan(2, at: doorNow.addingTimeInterval(3_600))))
        clock.now = doorNow.addingTimeInterval(25 * 3_600)
        let later = self.queue(FakeStaffRepository())
        #expect(await later.scans(eventId: "ev_1").map(\.id) == ["scan-2"], "Lo pendiente no caduca")
    }

    @Test func theShiftAndTheRulesAreKeptForTheAccount() async {
        let queue = queue(FakeStaffRepository())
        await queue.save(rules: doorRules(.perSession))
        await queue.save(shift: ScanShift(point: "Puerta 1", sessionId: "se_6"), eventId: "ev_1")
        let reopened = self.queue(FakeStaffRepository())
        let setup = await reopened.setup(eventId: "ev_1")
        #expect(setup.rules == doorRules(.perSession))
        #expect(setup.shift == ScanShift(point: "Puerta 1", sessionId: "se_6"))
        session.switchAccount()
        #expect(await reopened.setup(eventId: "ev_1").shift == nil)
    }

    // MARK: - Segunda revisión del PR #11

    /// Un archivo con estas entradas de la cuenta 1 en el evento 1.
    func holding(_ scans: [DoorScan]) -> MemoryScanStore {
        MemoryScanStore([StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: scans)])
    }

    /// Lo que contesta la API cuando mi permiso no alcanza lo que el teléfono dejó pasar.
    static let disputed = CheckinOutcome(
        clientId: "scan-1", attendeeId: "a1", result: .wrongSession, checkinId: nil, message: "Tu permiso es para otra función o día.",
        firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: false, scannedAtAdjusted: false
    )

    @Test func aWrongSessionOnAnEntryThePhoneLetInIsADisagreementThatIsHeld() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        // El teléfono la dio por buena; la API dice que no me toca (o que el boleto es de otra función: no se distingue).
        await repository.batches.answer([Self.disputed])
        #expect(await upload.value == .done)
        let held = try #require(await queue.scans(eventId: "ev_1").first)
        #expect(held.answer == .held(.disagreement, "Tu permiso es para otra función o día."), "No se pierde como contestada")
        #expect(queue.pendingCount(eventId: "ev_1") == 1)
        #expect(queue.heldCount(eventId: "ev_1") == 1)
        #expect(ScanHistoryViewModel.row(held).state == .held)
        #expect(ScanHistoryViewModel.row(held).detail == "Tu permiso es para otra función o día.")

        // El ciclo no la martilla.
        await queue.uploadAll()
        #expect(await repository.log.batches.count == 1)

        // `staffMe` contesta con Entrada vigente en el evento: se vuelve a mandar, en un lote nuevo con otra llave.
        let answered = Task { await queue.permissionsAnswered(profile([staffEvent("ev_1", grants: [grant(.checkin)])]), at: doorNow) }
        await repository.batches.requested()
        let retry = try #require(await repository.log.batches.last)
        #expect(retry.ids == ["scan-1"])
        #expect(retry.key != KeyMaker.key(1))
        await repository.batches.answer([Self.disputed])
        await answered.value
        #expect(queue.heldCount(eventId: "ev_1") == 1, "Sigue el desacuerdo: retenida otra vez")

        // «Subir ahora» también la manda.
        let now = Task { await queue.upload(eventId: "ev_1", retryingHeld: true) }
        await repository.batches.requested()
        #expect(await repository.log.batches.count == 3)
        await repository.batches.answer([Self.disputed])
        #expect(await now.value == .done)

        // Solo sale con «Descartar».
        #expect(await queue.discardHeld(eventId: "ev_1") == 1)
        #expect(await queue.scans(eventId: "ev_1").isEmpty)
    }

    @Test func authUnavailableLeavesTheBatchPendingNotHeld() async throws {
        // La API no pudo comprobar el token (HTTP 503 `auth_unavailable`): no contestó. El lote se queda con su llave.
        let repository = FailingCheckins(APIError.server([ServerError(message: "x", code: "auth_unavailable")]))
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .offline)
        let saved = try #require(await store.contents(owner: "cuenta-1", eventId: "ev_1"))
        #expect(saved.scans.first?.isPending == true)
        #expect(saved.scans.first?.isHeld == false)
        #expect(saved.batch?.key == KeyMaker.key(1), "Se vuelve a mandar igual, con su llave")
    }

    @Test func aDisagreementIsNotSentAgainWhileMyEntradaIsTheSame() async throws {
        let repository = ScriptedCheckins([Self.disputed])
        let queue = queue(repository)
        // La huella de mi Entrada cuando se retuvo: la del permiso g_1.
        queue.checkinFingerprint = { _ in "g_1" }
        #expect(await queue.record(doorScan(1)))
        _ = await queue.upload(eventId: "ev_1")
        let held = try #require(await queue.scans(eventId: "ev_1").first)
        #expect(held.answer == .held(.disagreement, "Tu permiso es para otra función o día."))
        #expect(held.heldFingerprint == "g_1")

        // `staffMe` contesta otra vez con la misma Entrada (al volver al frente, al volver la red): no se reenvía.
        let same = profile([staffEvent("ev_1", grants: [grant(.checkin, id: "g_1")])])
        await queue.permissionsAnswered(same, at: doorNow)
        await queue.permissionsAnswered(same, at: doorNow)
        #expect(await repository.keys.count == 1)

        // Cambió mi Entrada (me dieron otro permiso): se reenvía, una vez.
        queue.checkinFingerprint = { _ in "g_1,g_2" }
        let changed = profile([staffEvent("ev_1", grants: [grant(.checkin, id: "g_1"), grant(.checkin, id: "g_2", sessionId: "se_8")])])
        await queue.permissionsAnswered(changed, at: doorNow)
        #expect(await repository.keys.count == 2)
        #expect(try #require(await queue.scans(eventId: "ev_1").first).heldFingerprint == "g_1,g_2")
        await queue.permissionsAnswered(changed, at: doorNow)
        #expect(await repository.keys.count == 2)

        // «Subir ahora» lo manda siempre.
        _ = await queue.upload(eventId: "ev_1", retryingHeld: true)
        #expect(await repository.keys.count == 3)
    }

    @Test func theFingerprintOfAHeldDisagreementSurvivesReopening() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scans-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = StaffFeature.scanStore(directory: directory)
        let queue = queue(ScriptedCheckins([Self.disputed]), store: files)
        queue.checkinFingerprint = { _ in "g_1" }
        #expect(await queue.record(doorScan(1)))
        _ = await queue.upload(eventId: "ev_1")
        let reopened = self.queue(ScriptedCheckins(nil), store: StaffFeature.scanStore(directory: directory))
        #expect(try #require(await reopened.scans(eventId: "ev_1").first).heldFingerprint == "g_1")
    }

    @Test func withoutEntryInTheEventWhatWasHeldForPermissionIsSentOnceAndThatIsRemembered() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scans-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(await StaffFeature.scanStore(directory: directory).save(StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [
            doorScan(1).answered(.held(.permission, ScanQueue.permissionHeld), at: doorNow),
            doorScan(2).answered(.held(.rejected, "Fecha inválida."), at: doorNow),
        ])))
        // La API lo sigue rechazando por permiso (ya pasaron las 72 h).
        let repository = ScriptedCheckins(nil, error: AppError(.failed, code: "permission_denied"))
        let queue = queue(repository, store: StaffFeature.scanStore(directory: directory))
        // Sin el evento en mis permisos: lo retenido por permiso se manda una vez; lo rechazado por sus datos, no.
        await queue.permissionsAnswered(profile([]), at: doorNow)
        #expect(await repository.keys.count == 1)
        var scans = await queue.scans(eventId: "ev_1")
        #expect(scans.map(\.answer) == [.held(.permission, ScanQueue.permissionHeld), .held(.rejected, "Fecha inválida.")])
        #expect(scans.map(\.retriedWithoutEntry) == [true, false])

        // Ni con el evento sin Entrada, ni al volver a abrir la app: ya se mandó así.
        await queue.permissionsAnswered(profile([staffEvent("ev_1", grants: [grant(.totals)])]), at: doorNow)
        let reopened = self.queue(repository, store: StaffFeature.scanStore(directory: directory))
        await reopened.permissionsAnswered(profile([]), at: doorNow)
        #expect(await repository.keys.count == 1)
        scans = await reopened.scans(eventId: "ev_1")
        #expect(scans.map(\.retriedWithoutEntry) == [true, false], "Se guarda con la entrada")
        #expect(reopened.heldCount(eventId: "ev_1") == 2, "Sigue retenida: nunca se borra sola")

        // Con Entrada vigente sí vuelve, como siempre.
        await reopened.permissionsAnswered(profile([staffEvent("ev_1", grants: [grant(.checkin)])]), at: doorNow)
        #expect(await repository.keys.count == 2)
    }

    @Test func aStaffMeAnswerReleasesWhatWasHeldForPermissionButNotWhatWasRejectedForItsData() async {
        let repository = ScriptedCheckins(nil)
        let queue = queue(repository, store: holding([
            doorScan(1).answered(.held(.permission, ScanQueue.permissionHeld), at: doorNow),
            doorScan(2).answered(.held(.rejected, "Fecha inválida."), at: doorNow),
            doorScan(3).answered(.held(.disagreement, "Tu permiso es para otra función o día."), at: doorNow),
        ]))
        await queue.permissionsAnswered(profile([staffEvent("ev_1", grants: [grant(.checkin)])]), at: doorNow)
        #expect(await repository.keys.count == 1, "Un lote nuevo")
        let after = await queue.scans(eventId: "ev_1")
        #expect(after.map(\.isHeld) == [false, true, false])
        #expect(after[1].answer == .held(.rejected, "Fecha inválida."), "Lo rechazado por sus datos sale solo con «Subir ahora»")
    }

    @Test func discardingRemovesOnlyWhatIsHeld() async {
        let queue = queue(ScriptedCheckins(nil), store: holding([
            doorScan(1).answered(.held(.rejected, "Fecha inválida."), at: doorNow),
            doorScan(2),
        ]))
        #expect(await queue.discardHeld(eventId: "ev_1") == 1)
        #expect(await queue.scans(eventId: "ev_1").map(\.id) == ["scan-2"], "La pendiente se queda")
        #expect(queue.pendingCount(eventId: "ev_1") == 1)
    }

    @Test func anEventTheAPIDoesNotFindIsHeldWithItsReason() async {
        let queue = queue(FailingCheckins(AppError(.failed, code: "not_found")))
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        let scans = await queue.scans(eventId: "ev_1")
        #expect(scans.map(\.id) == ["scan-1"], "No se pierde")
        #expect(scans.first?.answer == .held(.rejected, "No encontramos ese evento."))
        #expect(queue.pendingCount(eventId: "ev_1") == 1)
    }

    @Test func uploadNowInTheHistorySendsWhatIsHeld() async {
        let repository = ScriptedCheckins(nil)
        let queue = queue(repository, store: holding([doorScan(1).answered(.held(.rejected, "Fecha inválida."), at: doorNow)]))
        let history = ScanHistoryViewModel(eventId: "ev_1", scans: queue, session: session, isOnline: { true })
        await history.load()
        #expect(history.heldCount == 1)
        await history.upload()
        #expect(await repository.keys.count == 1)
        #expect(history.heldCount == 0)
        #expect(history.visibleRows.first?.state == .uploaded)
    }

    @Test func whenTheServerCorrectsTheTimeTheListTakesWhatTheServerSays() async throws {
        // El reloj del teléfono estaba mal: la API registró la entrada con su hora (y su día). La de aquí no se anota:
        // se pide la lista al día.
        let roster = doorRoster([doorRegistration("r_1"), doorRegistration("r_2")])
        let lists = MemoryRosterStore([roster])
        let server = FakeStaffRepository(registrations: [])
        await server.setFailure(AppError(.offline))
        let rosters = OfflineRosters(store: lists, session: session, repository: server)
        let first = doorScan(1, people: ["r_1_a0"])
        let queue = queue(ScriptedCheckins(outcomes([first, doorScan(2, people: ["r_2_a0"])], adjusted: true)), rosters: rosters)
        #expect(await queue.record(first))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        #expect(await server.rosterRequests.map(\.since) == [roster.since], "Se pidió la lista al día")
        #expect(try #require(await lists.load(eventId: "ev_1")).registrations[0].checkins.isEmpty, "Sin respuesta, nada con la hora de aquí")
        #expect(await queue.marked(eventId: "ev_1").isEmpty, "Dónde cuenta lo dice la lista")

        // Con respuesta, lo que diga el servidor.
        let byServer = RosterCheckin(
            id: "ci_r_2_a0", attendeeId: "r_2_a0", sessionId: nil, dayId: "d_13", point: "Puerta 1",
            scannedAt: doorNow.addingTimeInterval(-7_200), scannedBy: "Daniel Ramírez"
        )
        await server.setFailure(nil)
        await server.setChanges([doorRegistration("r_2", checkins: [byServer])], serverTime: doorNow)
        #expect(await queue.record(doorScan(2, people: ["r_2_a0"])))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        let saved = try #require(await lists.load(eventId: "ev_1"))
        #expect(saved.registrations.first { $0.id == "r_2" }?.checkins == [byServer])
    }

    // MARK: - Paso 9a

    /// Un resultado de la API para una persona.
    static func result(
        _ scan: Int, _ result: CheckinOutcome.Result, message: String = "No.", sessionId: String? = nil, dayId: String? = nil
    ) -> CheckinOutcome {
        CheckinOutcome(
            clientId: "scan-\(scan)", attendeeId: "a\(scan)", result: result, checkinId: result == .accepted ? "ci_a\(scan)" : nil,
            message: message, firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: false, scannedAtAdjusted: false,
            sessionId: sessionId, dayId: dayId
        )
    }

    @Test func noAnswerTheAppDoesNotKnowCountsAsAnswered() async throws {
        let repository = GatedCheckins()
        let queue = queue(repository)
        for n in 1 ... 4 { #expect(await queue.record(doorScan(n))) }
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.answer([
            Self.result(1, .outOfScope, message: "Tu permiso no cubría esta entrada."),
            Self.result(2, .invalid, message: ""),
            Self.result(3, .other, message: "Algo nuevo."),
            Self.result(4, .accepted, message: "Entrada registrada."),
        ])
        #expect(await upload.value == .done)
        let scans = await queue.scans(eventId: "ev_1")
        #expect(scans.map(\.answer) == [
            .held(.outOfScope, "Tu permiso no cubría esta entrada."),
            .held(.rejected, "Los datos de esta entrada no se aceptaron."),
            .held(.unrecognized, "Algo nuevo. " + CheckinOutcome.unrecognizedMessage),
            .answered([Self.result(4, .accepted, message: "Entrada registrada.")]),
        ])
        #expect(scans.prefix(3).allSatisfy { $0.ticketCode == Vectors.dev }, "Retenida guarda su código: hace falta para volver a mandarla")
        #expect(queue.pendingCount(eventId: "ev_1") == 3, "No quedaron guardadas en el servidor: siguen pendientes")
        #expect(queue.heldCount(eventId: "ev_1") == 3)
        #expect(await queue.marked(eventId: "ev_1").map(\.attendeeId).sorted() == ["a1", "a2", "a3", "a4"], "Siguen contando en esta puerta")

        // Nada se borra solo: ni al día siguiente.
        clock.now = doorNow.addingTimeInterval(36 * 3_600)
        #expect(await self.queue(FakeStaffRepository()).scans(eventId: "ev_1").map(\.id) == ["scan-1", "scan-2", "scan-3"])
        let row = ScanHistoryViewModel.row(scans[0])
        #expect(row.state == .held)
        #expect(row.detail == "Tu permiso no cubría esta entrada.")
    }

    @Test func outOfScopeWithoutMessageSaysWhy() {
        let held = CheckinOutcome.hold(for: [Self.result(1, .outOfScope, message: "")])
        #expect(held?.0 == .outOfScope)
        #expect(held?.1 == CheckinOutcome.outOfScopeMessage)
    }

    @Test func outOfScopeIsSentAgainWhenMyEntradaChangesAndOnlyLeavesByDiscarding() async throws {
        let outside = [Self.result(1, .outOfScope, message: "Tu permiso no cubría esta entrada.")]
        let repository = ScriptedCheckins(outside)
        let queue = queue(repository)
        queue.checkinFingerprint = { _ in "g_1" }
        #expect(await queue.record(doorScan(1)))
        _ = await queue.upload(eventId: "ev_1")
        #expect(try #require(await queue.scans(eventId: "ev_1").first).heldFingerprint == "g_1")

        // La misma Entrada: la misma respuesta. No se reenvía.
        await queue.permissionsAnswered(profile([staffEvent("ev_1", grants: [grant(.checkin, id: "g_1")])]), at: doorNow)
        #expect(await repository.keys.count == 1)
        // Otra Entrada: se reenvía, una vez.
        queue.checkinFingerprint = { _ in "g_2" }
        let changed = profile([staffEvent("ev_1", grants: [grant(.checkin, id: "g_2")])])
        await queue.permissionsAnswered(changed, at: doorNow)
        await queue.permissionsAnswered(changed, at: doorNow)
        #expect(await repository.keys.count == 2)
        // Sin Entrada vigente no: eso es solo para lo retenido por permiso.
        await queue.permissionsAnswered(profile([]), at: doorNow)
        #expect(await repository.keys.count == 2)
        // «Subir ahora» siempre.
        _ = await queue.upload(eventId: "ev_1", retryingHeld: true)
        #expect(await repository.keys.count == 3)
        #expect(queue.heldCount(eventId: "ev_1") == 1)
        #expect(await queue.discardHeld(eventId: "ev_1") == 1)
        #expect(await queue.scans(eventId: "ev_1").isEmpty)
    }

    @Test func busyIsNoAnswerTheSameBatchGoesAgainWithItsKey() async throws {
        // Las subidas del evento esperaron demasiado su turno: la API no guardó nada.
        let busy = APIError.server([ServerError(message: "Intenta de nuevo en un momento.", code: "busy")])
        let queue = queue(FailingCheckins(busy))
        #expect(await queue.record(doorScan(1)))
        _ = await queue.upload(eventId: "ev_1")
        let saved = try #require(await store.contents(owner: "cuenta-1", eventId: "ev_1"))
        #expect(saved.scans.first?.isPending == true)
        #expect(saved.scans.first?.isHeld == false)
        #expect(saved.batch?.key == KeyMaker.key(1))
        let repository = ScriptedCheckins(nil)
        #expect(await self.queue(repository).upload(eventId: "ev_1") == .done)
        #expect(await repository.keys == [KeyMaker.key(1)], "El mismo lote, con su llave")
    }

    @Test func whereTheEntryWasSavedIsWhatTheAPISays() async throws {
        let roster = doorRoster([doorRegistration("r_1")])
        let lists = MemoryRosterStore([roster])
        let rosters = OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        let scan = doorScan(1, people: ["r_1_a0"])
        let answer = CheckinOutcome(
            clientId: "scan-1", attendeeId: "r_1_a0", result: .accepted, checkinId: "ci_1", message: "Entrada registrada.",
            firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: false, scannedAtAdjusted: false,
            sessionId: "se_9", dayId: "d_13"
        )
        let queue = queue(ScriptedCheckins([answer]), rosters: rosters)
        #expect(await queue.record(scan))
        #expect(await queue.upload(eventId: "ev_1") == .done)
        let checkin = try #require(await lists.load(eventId: "ev_1")?.registrations.first?.checkins.first)
        #expect(checkin.sessionId == "se_9")
        #expect(checkin.dayId == "d_13")
    }

    @Test func theServerTimeIsTakenOnlyFromAFreshAnswer() async throws {
        let serverTime = doorNow.addingTimeInterval(-300)
        let repository = GatedCheckins(serverTime: serverTime)
        let queue = queue(repository)
        let noted = ServerTimes()
        queue.serverTimeAnswered = { noted.times.append(($0, $1, $2)) }
        #expect(await queue.record(doorScan(1)))
        let first = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.fail(URLError(.timedOut))
        #expect(await first.value == .offline)

        // El mismo lote con su llave: la API contesta lo de la primera vez, con la hora de entonces. No sirve para medir.
        clock.now = doorNow.addingTimeInterval(3_600)
        let again = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(1)]))
        #expect(await again.value == .done)
        #expect(noted.times.isEmpty)

        // Un lote nuevo sí.
        #expect(await queue.record(doorScan(2)))
        let fresh = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(2)]))
        #expect(await fresh.value == .done)
        #expect(noted.times.map(\.0) == [serverTime])
        #expect(noted.times.map(\.1) == [.zero], "Lo que tardó")
        #expect(noted.times.map(\.2) == [doorNow.addingTimeInterval(3_600)], "La hora al recibirlo")
    }

    @Test func theServerTimeGoesWithWhatTheBatchTookSinceItLeftAndTheTimeItCameBack() async throws {
        // N13 y el reloj que no salta: el lote tarda 60 s en ir y venir, y a medio camino alguien atrasa el reloj del
        // teléfono una hora. Lo que tardó se cuenta desde que salió, con el reloj que no salta; la llegada, con la hora
        // del teléfono tal cual.
        let serverTime = doorNow.addingTimeInterval(30)
        let repository = GatedCheckins(serverTime: serverTime)
        let queue = queue(repository)
        let noted = ServerTimes()
        queue.serverTimeAnswered = { noted.times.append(($0, $1, $2)) }
        #expect(await queue.record(doorScan(1)))
        let upload = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        ticks.now = doorNow.addingTimeInterval(60)
        clock.now = doorNow.addingTimeInterval(60 - 3_600)
        await repository.batches.answer(outcomes([doorScan(1)]))
        #expect(await upload.value == .done)
        #expect(noted.times.map(\.0) == [serverTime])
        #expect(noted.times.map(\.1) == [.seconds(60)], "Lo que tardó desde que salió")
        #expect(noted.times.map(\.2) == [doorNow.addingTimeInterval(60 - 3_600)], "La hora del teléfono al recibirlo")
    }

    @Test func uploadNowKeepsTheMarkOfTheRetryWithoutEntry() async throws {
        let repository = ScriptedCheckins(nil, error: AppError(.failed, code: "permission_denied"))
        let queue = queue(repository, store: holding([doorScan(1).answered(.held(.permission, ScanQueue.permissionHeld), at: doorNow)]))
        await queue.permissionsAnswered(profile([]), at: doorNow)
        #expect(await repository.keys.count == 1, "La vez sin Entrada")
        // «Subir ahora»: la API la vuelve a rechazar.
        _ = await queue.upload(eventId: "ev_1", retryingHeld: true)
        #expect(await repository.keys.count == 2)
        #expect(try #require(await queue.scans(eventId: "ev_1").first).retriedWithoutEntry, "La marca se queda")
        await queue.permissionsAnswered(profile([]), at: doorNow)
        #expect(await repository.keys.count == 2, "Ya se mandó sin Entrada: no otra vez")
    }

    @Test func aHeldEntryIsNotWrittenInTheSavedList() async throws {
        // Una persona registrada y otra con un resultado que esta versión no conoce: la entrada queda retenida y no se
        // anota en la lista (al reenviarla, la API dirá lo de las dos).
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1", people: 2)])])
        let rosters = OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        func outcome(_ attendee: String, _ result: CheckinOutcome.Result) -> CheckinOutcome {
            CheckinOutcome(
                clientId: "scan-1", attendeeId: attendee, result: result, checkinId: "ci_\(attendee)", message: "Algo.",
                firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: false, scannedAtAdjusted: false
            )
        }
        let queue = queue(ScriptedCheckins([outcome("r_1_a0", .accepted), outcome("r_1_a1", .other)]), rosters: rosters)
        #expect(await queue.record(doorScan(1, people: ["r_1_a0", "r_1_a1"])))
        _ = await queue.upload(eventId: "ev_1")
        #expect(try #require(await queue.scans(eventId: "ev_1").first).isHeld)
        #expect(try #require(await lists.load(eventId: "ev_1")).registrations[0].checkins.isEmpty)
    }

    @Test func aGroupIsWrittenAtOnce() async {
        let queue = queue(FakeStaffRepository())
        #expect(await queue.record([doorScan(1), doorScan(2)]))
        await store.setFailures(save: true)
        #expect(await queue.record([doorScan(3), doorScan(4)]) == false)
        #expect(await queue.scans(eventId: "ev_1").map(\.id) == ["scan-1", "scan-2"], "Ni una ni otra")
    }
}

/// Los archivos de entradas como los dejó la versión anterior (8b).
@MainActor
@Suite("Servidores: la cola lee los archivos de la versión anterior")
struct ScanFilesFromTheEarlierVersionTests {
    let session = FakeStaffSession()

    /// Un archivo escrito por el 8b: sin `retriedWithoutEntry` ni el lugar de cada resultado, y con una entrada dada por
    /// contestada con un resultado que no conocía (`other`, ya sin su código).
    static let written = """
    {"version":1,"owner":"cuenta-1","eventId":"ev_1","scans":[
    {"id":"scan-1","byHand":false,"people":[{"id":"a1","name":"Persona a1","credentials":[]}],"scannedAt":1797094800000,
     "point":"Puerta 1","offline":true,"registrationId":"r_1","contactName":"Registro 1","scannedBy":"Daniel Ramírez",
     "outcomes":[{"attendeeId":"a1","result":"other","message":"Tu permiso no cubría esta entrada.","replacedLaterScan":false,
     "scannedAtAdjusted":false}],"answeredAt":1797094860000},
    {"id":"scan-2","byHand":false,"people":[{"id":"a2","name":"Persona a2","credentials":[]}],"scannedAt":1797094800000,
     "point":"Puerta 1","offline":true,"registrationId":"r_2","contactName":"Registro 2","scannedBy":"Daniel Ramírez",
     "outcomes":[{"attendeeId":"a2","result":"accepted","checkinId":"ci_a2","message":"Entrada registrada.",
     "replacedLaterScan":false,"scannedAtAdjusted":false}],"answeredAt":1797094860000},
    {"id":"scan-3","ticketCode":"AMI1.x","byHand":false,"people":[{"id":"a3","name":"Persona a3","credentials":[]}],
     "scannedAt":1797094800000,"point":"Puerta 1","offline":true,"registrationId":"r_3","contactName":"Registro 3",
     "scannedBy":"Daniel Ramírez","held":"permission","heldReason":"Tu permiso venció.","answeredAt":1797094860000},
    {"id":"scan-4","ticketCode":"AMI1.y","byHand":false,"people":[{"id":"a4","name":"Persona a4","credentials":[]}],
     "scannedAt":1797094800000,"point":"Puerta 1","offline":false,"registrationId":"r_4","contactName":"Registro 4",
     "scannedBy":"Daniel Ramírez"}
    ],"batch":{"key":"00000000-0000-0000-0000-000000000009","scanIds":["scan-4"]}}
    """

    @Test func aHoldReasonThisVersionDoesNotKnowIsHeldAsUnrecognized() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scans-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = StaffFeature.scanStore(directory: directory)
        #expect(await files.save(StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [])))
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first)
        let future = """
        {"version":1,"owner":"cuenta-1","eventId":"ev_1","scans":[
        {"id":"scan-1","ticketCode":"AMI1.x","byHand":false,"people":[{"id":"a1","name":"Persona a1","credentials":[]}],
         "scannedAt":1797094800000,"point":"Puerta 1","offline":true,"registrationId":"r_1","contactName":"Registro 1",
         "scannedBy":"Daniel Ramírez","held":"algo_que_no_existe","heldReason":"Motivo nuevo.","answeredAt":1797094860000}
        ]}
        """
        try Data(future.utf8).write(to: directory.appendingPathComponent(name))
        let queue = ScanQueue(store: StaffFeature.scanStore(directory: directory), session: session, repository: ScriptedCheckins(nil), rosters: nil, deviceId: nil)
        let scan = try #require(await queue.scans(eventId: "ev_1").first)
        #expect(scan.answer == .held(.unrecognized, "Motivo nuevo."), "Retenida, no pendiente ni contestada")
        #expect(scan.ticketCode == "AMI1.x")
        #expect(queue.heldCount(eventId: "ev_1") == 1)
    }

    @Test func whatTheEarlierVersionGaveUpOnIsHeldAndNothingIsLost() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scans-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        // El nombre del archivo lo pone el almacén: se escribe uno y se pisa con lo del 8b.
        let files = StaffFeature.scanStore(directory: directory)
        #expect(await files.save(StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [])))
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first)
        try Data(Self.written.utf8).write(to: directory.appendingPathComponent(name))

        let clock = Clock(Date(milliseconds: 1_797_094_900_000))
        let repository = ScriptedCheckins(nil)
        let queue = ScanQueue(
            store: StaffFeature.scanStore(directory: directory), session: session, repository: repository, rosters: nil,
            changes: ScanLog(), deviceId: "telefono-1", now: { clock.now }, newKey: { UUID() }
        )
        let scans = await queue.scans(eventId: "ev_1")
        #expect(scans.map(\.id) == ["scan-1", "scan-2", "scan-3", "scan-4"], "Nada se pierde")
        #expect(scans[0].answer == .held(.unrecognized, "Tu permiso no cubría esta entrada. " + CheckinOutcome.earlierVersionMessage))
        #expect(scans[1].answer == .answered([CheckinOutcome(
            clientId: "scan-2", attendeeId: "a2", result: .accepted, checkinId: "ci_a2", message: "Entrada registrada.",
            firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: false, scannedAtAdjusted: false
        )]))
        #expect(scans[2].answer == .held(.permission, "Tu permiso venció."))
        #expect(scans[2].retriedWithoutEntry == false, "Todavía no se manda sin Entrada: le toca su vez")
        #expect(scans[3].isPending)
        #expect(scans[3].offline == false, "Lo que se decidió al escanear")
        #expect(queue.pendingCount(eventId: "ev_1") == 3)
        #expect(queue.heldCount(eventId: "ev_1") == 2)

        // El lote en camino sale igual, con su llave; luego lo retenido por permiso, una vez, en uno nuevo.
        _ = await queue.upload(eventId: "ev_1")
        #expect(await repository.keys == [UUID(uuidString: "00000000-0000-0000-0000-000000000009")!])
        await queue.permissionsAnswered(profile([]), at: clock.now)
        #expect(await repository.keys.count == 2)
        // Lo que esa versión dio por contestado sin entenderlo vuelve con «Subir ahora».
        _ = await queue.upload(eventId: "ev_1", retryingHeld: true)
        #expect(await repository.keys.count == 3)
        #expect(queue.pendingCount(eventId: "ev_1") == 0)
    }
}

/// Lo que borra las listas y los permisos guardados no se lleva una entrada pendiente.
///
/// Son **guardas**: la cola no está conectada a esos caminos, así que hoy no hay código que puedan hacer fallar. Están
/// para que nadie la conecte (que perder el permiso, la regla de 24 h o los 7 días sin servidor borren también la cola).
@MainActor
@Suite("Servidores: guarda, la cola no sigue las reglas de borrado de la lista")
struct ScanQueueSurvivesRosterRulesTests {
    let session = FakeStaffSession()
    let lists = MemoryRosterStore()
    let profiles = MemoryProfileStore()
    let scans = MemoryScanStore()
    let clock = Clock(december12)

    private func entry(_ repository: any StaffRepository) -> StaffEntryViewModel {
        let clock = clock
        return StaffEntryViewModel(
            repository: repository,
            session: session,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()),
            savedProfile: OfflineProfile(store: profiles, session: session),
            now: { clock.now }
        )
    }

    private func pending(_ eventId: String) async {
        let queue = ScanQueue(store: scans, session: session, repository: FakeStaffRepository(), rosters: nil, deviceId: nil)
        #expect(await queue.record(doorScan(1, eventId: eventId)))
        await _ = lists.save(StoredRoster(
            eventId: eventId, owner: "cuenta-1", scope: "event", registrations: [registration("r_1")],
            since: december12, syncedAt: december12, ticketKeys: []
        ))
    }

    private func stillPending(_ eventId: String) async {
        #expect(await scans.contents(owner: "cuenta-1", eventId: eventId)?.pending.map(\.id) == ["scan-1"])
        let queue = ScanQueue(store: scans, session: session, repository: FakeStaffRepository(), rosters: nil, deviceId: nil)
        #expect(await queue.scans(eventId: eventId).map(\.id) == ["scan-1"], "Y la cuenta la sigue viendo para subirla")
    }

    @Test func guardLosingThePermission() async {
        await pending("ev_1")
        await entry(FakeStaffRepository(profile: profile([staffEvent(grants: [grant(.totals)])]))).load()
        #expect(await lists.eventIds() == [], "La lista se borró")
        await stillPending("ev_1")
    }

    @Test func guardADayAfterItExpiredWithoutConnection() async {
        await pending("ev_1")
        let expiring = staffEvent(grants: [grant(.checkin, expiresAt: december12)])
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: profile([expiring]), savedAt: december12.addingTimeInterval(-3_600)))
        clock.now = december12.addingTimeInterval(25 * 3_600)
        await entry(FakeStaffRepository(failing: true)).load()
        #expect(await lists.eventIds() == [], "La lista se borró")
        await stillPending("ev_1")
    }

    @Test func guardSevenDaysWithoutTheServer() async {
        await pending("ev_play")
        await _ = profiles.save(StoredStaffProfile(owner: "cuenta-1", profile: .sample, savedAt: december12))
        clock.now = december12.addingTimeInterval(7 * 86_400 + 60)
        await entry(FakeStaffRepository(failing: true)).load()
        #expect(await profiles.contents == nil, "Los permisos guardados se borraron")
        #expect(await lists.eventIds() == [])
        await stillPending("ev_play")
    }
}
