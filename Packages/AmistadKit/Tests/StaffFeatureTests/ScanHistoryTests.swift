import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

@MainActor
@Suite("Servidores: el historial del turno y los avisos de lo que falta subir")
struct ScanHistoryTests {
    let session = FakeStaffSession()
    let store = MemoryScanStore()

    func queue(_ repository: any CheckinRepository) -> ScanQueue {
        ScanQueue(store: store, session: session, repository: repository, rosters: nil, deviceId: nil, now: { doorNow })
    }

    @Test func theNewestFirstWithItsStateAndThePendingCount() async {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        #expect(await queue.record(doorScan(2, people: ["a2", "a3"], at: doorNow.addingTimeInterval(60))))
        let model = ScanHistoryViewModel(eventId: "ev_1", scans: queue, session: session, isOnline: { true })
        await model.load()
        #expect(model.visibleRows.map(\.id) == ["scan-2", "scan-1"])
        #expect(model.visibleRows[0].subtitle == "2 personas · \(Fmt.time(doorNow.addingTimeInterval(60))) · Puerta 1 · sin señal")
        #expect(model.visibleRows[0].state == .pending)
        #expect(model.visibleRows[0].detail == "Pendiente de subir")
        #expect(model.pendingCount == 2)

        let upload = Task { await model.upload() }
        await repository.batches.requested()
        #expect(model.isUploading)
        await repository.batches.answer(outcomes([doorScan(1), doorScan(2, people: ["a2", "a3"])]))
        await upload.value
        #expect(model.pendingCount == 0)
        #expect(model.visibleRows.map(\.state) == [.uploaded, .uploaded])
        #expect(model.visibleRows[0].detail == "Subida")
        #expect(model.uploadProblem == nil)
    }

    @Test func whyItCouldNotUpload() async {
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        var online = false
        let model = ScanHistoryViewModel(eventId: "ev_1", scans: queue, session: session, isOnline: { online })
        for (error, problem) in [
            (URLError(.notConnectedToInternet) as any Error, "Sin señal. Se suben solas cuando vuelva."),
            (AppError(.failed, code: "internal_error"), "No pudimos subir las entradas. Inténtalo de nuevo. Se vuelve a intentar solo."),
            (AppError(.unauthenticated, code: "unauthenticated"), "Tu sesión terminó. Se suben cuando vuelvas a entrar con esta cuenta."),
        ] {
            let upload = Task { await model.upload() }
            await repository.batches.requested()
            await repository.batches.fail(error)
            await upload.value
            #expect(model.uploadProblem == problem)
        }
        online = true
        let upload = Task { await model.upload() }
        await repository.batches.requested()
        await repository.batches.fail(URLError(.timedOut))
        await upload.value
        #expect(model.uploadProblem == "La API no contestó. Se vuelve a intentar solo.")
    }

    @Test func theRowsOfAnotherSessionAreNotShown() async {
        let queue = queue(FakeStaffRepository())
        #expect(await queue.record(doorScan(1)))
        let model = ScanHistoryViewModel(eventId: "ev_1", scans: queue, session: session, isOnline: { true })
        await model.load()
        #expect(model.visibleRows.count == 1)
        session.switchAccount()
        #expect(model.visibleRows.isEmpty)
        await model.load()
        #expect(model.visibleRows.isEmpty, "La otra cuenta no ve estas entradas")
    }

    @Test func eachServerAnswerOfMyPermissionsReleasesWhatWasHeldThere() async {
        // La app conecta la entrada con la cola: cada respuesta de `staffMe` vuelve a mandar lo retenido por permiso.
        let repository = GatedCheckins()
        let queue = queue(repository)
        #expect(await queue.record(doorScan(1)))
        let refused = Task { await queue.upload(eventId: "ev_1") }
        await repository.batches.requested()
        await repository.batches.fail(AppError(.failed, code: "permission_denied"))
        _ = await refused.value
        let entry = StaffEntryViewModel(
            repository: FakeStaffRepository(profile: profile([staffEvent("ev_1", grants: [grant(.checkin)])])),
            session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            serverAnswered: { profile, date in await queue.permissionsAnswered(profile, at: date) },
            now: { doorNow }
        )
        let loading = Task { await entry.load() }
        await repository.batches.requested()
        await repository.batches.answer(outcomes([doorScan(1)]))
        await loading.value
        #expect(queue.pendingCount(eventId: "ev_1") == 0)
        #expect(await repository.log.batches.count == 2)
    }

    @Test func whatTheEntrySaysBeforeSigningOut() async {
        let queue = queue(GatedCheckins())
        let entry = StaffEntryViewModel(
            repository: FakeStaffRepository(),
            session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            unsentScans: { queue.pendingTotal }
        )
        #expect(entry.unsentNotice == nil)
        #expect(await queue.record(doorScan(1)))
        #expect(entry.unsentNotice == "Tienes 1 entrada marcada sin subir. No se borra: se sube cuando vuelvas a entrar con esta cuenta y haya señal.")
        #expect(await queue.record(doorScan(2)))
        #expect(entry.unsentNotice == "Tienes 2 entradas marcadas sin subir. No se borra: se sube cuando vuelvas a entrar con esta cuenta y haya señal.")
        #expect(ScanText.othersUnsent(0) == nil)
        #expect(ScanText.othersUnsent(3) == "Hay 3 entradas sin subir de otra cuenta en este teléfono. Se sube cuando esa cuenta vuelva a entrar.")
    }
}

@MainActor
@Suite("Servidores: la lista al escanear")
struct RosterForScanningTests {
    let session = FakeStaffSession()

    @Test func atTheStartOfTheShiftTheListIsDownloadedWholeAndReplaced() async throws {
        // Un registro que se movió a una función fuera de mi alcance no llega con `since`: la bajada completa lo quita.
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_old"), doorRegistration("r_1")])])
        let repository = FakeStaffRepository(registrations: [doorRegistration("r_1"), doorRegistration("r_2")])
        let rosters = OfflineRosters(store: lists, session: session, repository: repository)
        let result = await rosters.sync(eventId: "ev_1", scope: "event", keys: [], full: true)
        #expect(result.status == .synced)
        #expect(result.roster?.registrations.map(\.id) == ["r_1", "r_2"])
        #expect(await repository.rosterRequests.map(\.since) == [nil])
        // Después, solo lo que cambió.
        _ = await rosters.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(await repository.rosterRequests.last?.since != nil)
    }

    @Test func aFullRequestThatArrivesWhileAnUpdateRunsIsNotLost() async throws {
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1")])])
        let repository = GatedRoster()
        let rosters = OfflineRosters(store: lists, session: session, repository: repository)
        let update = Task { await rosters.sync(eventId: "ev_1", scope: "event", keys: []) }
        await repository.pages.requested()
        // Las dos se piden en la cola del hilo principal antes de que la respuesta despierte a la primera.
        let full = Task { await rosters.sync(eventId: "ev_1", scope: "event", keys: [], full: true) }
        let delta = Task { await rosters.sync(eventId: "ev_1", scope: "event", keys: []) }
        await repository.pages.answer(page([]))
        await repository.pages.requested()
        await repository.pages.answer(page([doorRegistration("r_2")]))
        _ = await (update.value, full.value, delta.value)
        let requests = await repository.log.requests
        #expect(requests.count == 2)
        #expect(requests[0].since != nil)
        #expect(requests[1].since == nil, "La que se pidió completa, aunque después se pidiera otra que no")
    }

    @Test func whatTheAPIAnsweredIsNotedInTheListOfItsAccountOnly() async throws {
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1", people: 2)])])
        let rosters = OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        let entry = RosterCheckin(id: "ci_1", attendeeId: "r_1_a0", sessionId: nil, dayId: nil, point: "Puerta 1", scannedAt: doorNow, scannedBy: "Daniel")
        let badge = RosterCredential(attendeeId: "r_1_a0", kind: .badge, deliveredAt: doorNow)
        let before = rosters.version(of: "ev_1")
        await rosters.record(checkins: [entry], credentials: [badge, badge], eventId: "ev_1")
        var saved = try #require(await lists.load(eventId: "ev_1"))
        #expect(saved.registrations[0].checkins == [entry])
        #expect(saved.registrations[0].credentials == [badge], "Una credencial no se repite")
        #expect(rosters.version(of: "ev_1") == before + 1, "Las pantallas vuelven a leerla")

        // La misma entrada, ahora con la hora más temprana de otro teléfono: se reemplaza.
        let earlier = RosterCheckin(id: "ci_1", attendeeId: "r_1_a0", sessionId: nil, dayId: nil, point: nil, scannedAt: doorNow.addingTimeInterval(-60), scannedBy: "Ana")
        await rosters.record(checkins: [earlier], credentials: [], eventId: "ev_1")
        saved = try #require(await lists.load(eventId: "ev_1"))
        #expect(saved.registrations[0].checkins == [earlier])

        // Una lista que no es de la cuenta con sesión no se toca.
        let foreign = StoredRoster(
            eventId: "ev_2", owner: "cuenta-9", scope: "event", registrations: [doorRegistration("r_1", people: 2)],
            since: doorNow, syncedAt: doorNow, ticketKeys: []
        )
        await _ = lists.save(foreign)
        await rosters.record(checkins: [entry], credentials: [], eventId: "ev_2")
        #expect(await lists.load(eventId: "ev_2") == foreign)
    }

    @Test func aListRemovedMeanwhileIsNotWrittenBack() async throws {
        let lists = SlowSaveStore()
        let setup = Task { await lists.save(doorRoster([doorRegistration("r_1")])) }
        await lists.saves.requested()
        await lists.saves.answer(true)
        _ = await setup.value
        let rosters = OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        let entry = RosterCheckin(id: "ci_1", attendeeId: "r_1_a0", sessionId: nil, dayId: nil, point: nil, scannedAt: doorNow, scannedBy: "")
        let recording = Task { await rosters.record(checkins: [entry], credentials: [], eventId: "ev_1") }
        await lists.saves.requested()
        let forgetting = Task { await rosters.forget(["ev_1"]) }
        await settle()
        await lists.saves.answer(true)
        _ = await (recording.value, forgetting.value)
        #expect(await lists.load(eventId: "ev_1") == nil)
        #expect(await rosters.saved(eventId: "ev_1", scope: "event") == nil, "Tampoco en memoria")
    }
}
