import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

@MainActor
@Suite("Servidores: la lista guardada y su sincronización")
struct OfflineRostersTests {
    private let session = FakeStaffSession()
    private let store = MemoryRosterStore()
    private let gated = GatedRoster()
    private let first = Date(timeIntervalSince1970: 1_000)
    private let later = Date(timeIntervalSince1970: 2_000)

    private func rosters(_ repository: (any RosterRepository)? = nil, pageSize: Int = 2) -> OfflineRosters {
        OfflineRosters(store: store, session: session, repository: repository ?? gated, pageSize: pageSize, now: { Date(timeIntervalSince1970: 5_000) })
    }

    /// Una bajada completa de dos páginas, contestada con la compuerta.
    private func downloadTwoPages(_ model: OfflineRosters, scope: String = "event") async -> OfflineRosters.Result {
        let sync = Task { await model.sync(eventId: "ev_1", scope: scope, keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_1"), registration("r_2")], next: "c1", serverTime: first))
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_3")], serverTime: later))
        return await sync.value
    }

    // MARK: - Bajar

    @Test func theFirstDownloadTakesEveryPageAndKeepsTheFirstServerTime() async {
        let model = rosters()
        let result = await downloadTwoPages(model)

        #expect(result.status == .synced)
        let roster = result.roster
        #expect(roster?.registrations.map(\.id) == ["r_1", "r_2", "r_3"])
        #expect(roster?.since == first, "El `since` es el de la primera página, no el de la última")
        #expect(roster?.syncedAt == Date(timeIntervalSince1970: 5_000))
        #expect(roster?.owner == "cuenta-1")
        #expect(await gated.log.requests == [
            .init(eventId: "ev_1", first: 2, after: nil, since: nil),
            .init(eventId: "ev_1", first: 2, after: "c1", since: nil),
        ])
        #expect(await store.load(eventId: "ev_1") == roster, "Se guarda al terminar")
    }

    @Test func theFirstDownloadLeavesOutWhatIsCancelledOrExpired() async {
        // La API no los manda sin `since`; si llegaran, no ocupan lugar en la lista.
        let model = rosters(FakeStaffRepository(registrations: [
            registration("r_1"), registration("r_2", status: .cancelled), registration("r_3", status: .expired),
            registration("r_4", status: .pendingPayment), registration("r_5", status: .waitlisted),
        ]), pageSize: 10)
        let result = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(result.roster?.registrations.map(\.id) == ["r_1", "r_4"])
    }

    @Test func oneThatEndsUpOnTheWaitlistHoldsNoPlace() {
        // `staffRoster` deja fuera la lista de espera, con y sin `since`: si llegara uno, no ocupa lugar.
        let base = StoredRoster(
            eventId: "ev_1", owner: "o", scope: "event", registrations: [registration("r_1"), registration("r_2")],
            since: first, syncedAt: first, ticketKeys: []
        )
        let applied = base.applying([registration("r_1", status: .waitlisted)], since: later, syncedAt: later, ticketKeys: [])
        #expect(applied.registrations.map(\.id) == ["r_2"])
    }

    @Test func aCutDownloadIsNeverShownAndResumesWhereItStopped() async {
        let model = rosters()
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_1"), registration("r_2")], next: "c1", serverTime: first))
        await gated.pages.requested()
        // Se cae la red a la mitad.
        await gated.pages.fail(AppError(.offline))
        let cut = await sync.value
        #expect(cut.status == .offline)
        #expect(cut.roster == nil, "Una lista a medias no se presenta")
        #expect(await store.load(eventId: "ev_1") == nil, "Ni se guarda")
        #expect(model.downloading(eventId: "ev_1")?.count == 2)

        // La siguiente sigue desde la página que faltaba.
        let resume = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_3")], serverTime: later))
        let done = await resume.value
        #expect(done.roster?.registrations.map(\.id) == ["r_1", "r_2", "r_3"])
        #expect(done.roster?.since == first)
        #expect(await gated.log.requests.map(\.after) == [nil, "c1", "c1"])
        #expect(model.downloading(eventId: "ev_1") == nil)
    }

    @Test func aCutDownloadWithOtherPermissionsStartsOver() async {
        let model = rosters()
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_1"), registration("r_2")], next: "c1"))
        await gated.pages.requested()
        await gated.pages.fail(AppError(.offline))
        _ = await sync.value

        // Ahora solo tengo una función: lo que llegó con el otro alcance no sirve.
        let again = Task { await model.sync(eventId: "ev_1", scope: "session:se_1", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_9")]))
        let result = await again.value
        #expect(result.roster?.registrations.map(\.id) == ["r_9"])
        #expect(await gated.log.requests.last?.after == nil)
    }

    // MARK: - Actualizar

    @Test func afterwardsOnlyWhatChangedIsAskedAndApplied() async {
        let model = rosters()
        _ = await downloadTwoPages(model)

        let update = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        let changed = registration("r_2", "Ana T. Ramírez", payment: .pending, due: 25000)
        await gated.pages.answer(page([changed, registration("r_1", status: .cancelled), registration("r_4")], serverTime: later))
        let result = await update.value

        #expect(await gated.log.requests.last == .init(eventId: "ev_1", first: 2, after: nil, since: first))
        #expect(result.status == .synced)
        #expect(result.roster?.registrations.map(\.id) == ["r_2", "r_3", "r_4"], "Lo cancelado se quita; lo nuevo entra")
        #expect(result.roster?.registrations.first { $0.id == "r_2" } == changed)
        #expect(result.roster?.since == later)
    }

    @Test func changesInSeveralPagesKeepTheFirstServerTime() async {
        let model = rosters()
        _ = await downloadTwoPages(model)
        let third = Date(timeIntervalSince1970: 3_000)

        let update = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_4"), registration("r_5")], next: "u1", serverTime: later))
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_6")], serverTime: third))
        let result = await update.value

        #expect(await gated.log.requests.suffix(2) == [
            .init(eventId: "ev_1", first: 2, after: nil, since: first),
            .init(eventId: "ev_1", first: 2, after: "u1", since: first),
        ])
        #expect(result.roster?.registrations.map(\.id) == ["r_1", "r_2", "r_3", "r_4", "r_5", "r_6"])
        #expect(result.roster?.since == later, "El `since` que sigue es el de la primera página de los cambios")
    }

    @Test func applyingTheSameChangesTwiceGivesTheSame() {
        let base = StoredRoster(
            eventId: "ev_1", owner: "o", scope: "event",
            registrations: [registration("r_1"), registration("r_2")],
            since: first, syncedAt: first, ticketKeys: []
        )
        let changes = [registration("r_1", status: .expired), registration("r_2", "Otro nombre"), registration("r_5")]
        let once = base.applying(changes, since: later, syncedAt: later, ticketKeys: [])
        let twice = once.applying(changes, since: later, syncedAt: later, ticketKeys: [])
        #expect(once == twice)
        #expect(once.registrations.map(\.id) == ["r_2", "r_5"])
        #expect(once.registrations[0].contactName == "Otro nombre")
    }

    @Test func aCutUpdateAppliesNothingAndRepeatsFromTheSameSince() async {
        let model = rosters()
        let downloaded = await downloadTwoPages(model)

        let update = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_1", status: .cancelled)], next: "u1", serverTime: later))
        await gated.pages.requested()
        await gated.pages.fail(AppError(.offline))
        let cut = await update.value
        #expect(cut.status == .offline)
        #expect(cut.roster == downloaded.roster, "Se queda la lista de antes, completa")

        let retry = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([], serverTime: later))
        _ = await retry.value
        #expect(await gated.log.requests.map(\.since).suffix(3) == [first, first, first])
    }

    @Test func otherPermissionsDownloadTheWholeListAgain() async {
        let model = rosters()
        _ = await downloadTwoPages(model)
        let sync = Task { await model.sync(eventId: "ev_1", scope: "day:d_1", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_7")]))
        let result = await sync.value
        #expect(await gated.log.requests.last?.since == nil, "Bajada completa")
        #expect(result.roster?.registrations.map(\.id) == ["r_7"])
        #expect(result.roster?.scope == "day:d_1")
    }

    // MARK: - Una a la vez

    @Test func oneAtATimeAndOneAskedMeanwhileIsNotLost() async {
        let model = rosters(pageSize: 10)
        let firstSync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        // Mientras va la primera, piden otras dos: no salen ahora.
        let second = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        let third = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await settle()
        #expect(await gated.log.requests.count == 1)

        await gated.pages.answer(page([registration("r_1")], serverTime: first))
        // Al terminar la primera se pide una vez más (con `since`), para las dos que esperaban.
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_2")], serverTime: later))
        let results = [await firstSync.value, await second.value, await third.value]
        #expect(await gated.log.requests.count == 2)
        #expect(await gated.log.requests.last?.since == first)
        #expect(results.allSatisfy { $0.roster?.registrations.map(\.id) == ["r_1", "r_2"] }, "Todas reciben la última")
    }

    @Test func differentEventsDoNotWaitForEachOther() async {
        let model = rosters(pageSize: 10)
        let one = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        let two = Task { await model.sync(eventId: "ev_2", scope: "event", keys: []) }
        await gated.pages.requested(2)
        await gated.pages.answer(page([registration("r_1")]))
        await gated.pages.answer(page([registration("r_2")]))
        _ = await one.value
        _ = await two.value
        #expect(Set(await gated.log.requests.map(\.eventId)) == ["ev_1", "ev_2"])
    }

    // MARK: - Sesión, dueño y permisos

    @Test func whatArrivesWithAnotherSessionIsNotSavedNorReturned() async {
        let model = rosters(pageSize: 10)
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        session.switchAccount()
        await gated.pages.answer(page([registration("r_1")]))
        let result = await sync.value
        #expect(result.status == .sessionChanged)
        #expect(result.roster == nil)
        #expect(await store.load(eventId: "ev_1") == nil)
        #expect(model.downloading(eventId: "ev_1") == nil, "Lo que llegó a medias tampoco se sigue")
    }

    @Test func afterASessionChangeNoMorePagesAreAsked() async {
        // A media bajada.
        let model = rosters()
        let download = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        session.switchAccount()
        await gated.pages.answer(page([registration("r_1"), registration("r_2")], next: "c1"))
        await settle()
        #expect(await gated.log.requests.count == 1, "La página siguiente sería de la otra sesión")
        await gated.pages.fail(CancellationError())
        #expect(await download.value.status == .sessionChanged)

        // A media actualización.
        _ = await downloadTwoPages(model)
        let update = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        let asked = await gated.log.requests.count
        session.switchAccount()
        await gated.pages.answer(page([registration("r_4"), registration("r_5")], next: "u1"))
        await settle()
        #expect(await gated.log.requests.count == asked)
        await gated.pages.fail(CancellationError())
        #expect(await update.value.status == .sessionChanged)
    }

    @Test func aListOfAnotherAccountIsNotDeliveredAndIsRemoved() async {
        await _ = store.save(StoredRoster(
            eventId: "ev_1", owner: "otra-cuenta", scope: "event", registrations: [registration("r_1")],
            since: first, syncedAt: first, ticketKeys: []
        ))
        let model = rosters()
        #expect(await model.saved(eventId: "ev_1", scope: "event") == nil)
        #expect(await store.load(eventId: "ev_1") == nil)
    }

    @Test func withoutConnectionTheSavedListStays() async {
        let model = rosters()
        let downloaded = await downloadTwoPages(model)
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.fail(AppError(.offline))
        let offline = await sync.value
        #expect(offline.status == .offline)
        #expect(offline.roster == downloaded.roster)

        let failing = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.fail(AppError(.failed, code: "internal_error"))
        let failed = await failing.value
        #expect(failed.status == .failed(AppError(.failed, code: "internal_error")))
        #expect(failed.roster == downloaded.roster)
    }

    @Test func withoutConnectionAListOfOtherPermissionsIsNotDelivered() async {
        let model = rosters()
        _ = await downloadTwoPages(model)
        // Ahora solo tengo una función: la lista de todo el evento ya no es la mía, ni sin red.
        let sync = Task { await model.sync(eventId: "ev_1", scope: "session:se_1", keys: []) }
        await gated.pages.requested()
        await gated.pages.fail(AppError(.offline))
        let offline = await sync.value
        #expect(offline.status == .offline)
        #expect(offline.roster == nil)
    }

    @Test func losingTheCheckinPermissionRemovesTheList() async {
        let model = rosters()
        _ = await downloadTwoPages(model)
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.fail(AppError(.failed, code: "permission_denied"))
        let result = await sync.value
        #expect(result.status == .noPermission)
        #expect(result.roster == nil)
        #expect(await store.load(eventId: "ev_1") == nil)
    }

    @Test func keepOnlyRemovesTheEventsWithoutPermission() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        _ = await model.sync(eventId: "ev_2", scope: "event", keys: [])
        #expect(await store.eventIds() == ["ev_1", "ev_2"])

        await model.keep(only: ["ev_2"])
        #expect(await store.eventIds() == ["ev_2"])
        await model.keep(only: [])
        #expect(await store.eventIds() == [])
    }

    @Test func endingTheSessionRemovesEverythingAndAFailedRemovalIsRetried() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        await store.setFailures(remove: true)
        session.isSignedIn = false
        await model.sessionChanged()
        #expect(await store.eventIds() == ["ev_1"], "No se pudo borrar")
        #expect(await store.markedForRemoval == ["ev_1"], "Queda marcada: no se entrega")

        // Sin sesión, la siguiente operación lo vuelve a intentar.
        await store.setFailures(remove: false)
        #expect(await model.saved(eventId: "ev_1", scope: "event") == nil)
        #expect(await store.eventIds() == [])
    }

    @Test func signingOutAndInRemovesTheOldListButKeepsTheNewOne() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        session.isSignedIn = false
        session.isSignedIn = true
        // Ya se borró al salir (la sesión que la bajó terminó); al entrar no se borra nada más.
        await model.sessionChanged()
        #expect(await model.saved(eventId: "ev_1", scope: "event") == nil)
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        await model.sessionChanged()
        #expect(await model.saved(eventId: "ev_1", scope: "event") != nil)
    }

    @Test func launchingWithoutSessionClears() async {
        await _ = store.save(StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: [], since: first, syncedAt: first, ticketKeys: []
        ))
        session.isSignedIn = false
        let model = rosters()
        await model.launched(protectedDataAvailable: false)
        #expect(await store.eventIds() == ["ev_1"], "Antes del primer desbloqueo no se toca")
        await model.launched(protectedDataAvailable: true)
        #expect(await store.eventIds() == [])
    }

    @Test func theKeysAreKeptWithTheList() async {
        let key = TicketKey(keyId: "k2", algorithm: "Ed25519", publicKey: "BBBB", pem: "PEM", isCurrent: true)
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        let result = await model.sync(eventId: "ev_1", scope: "event", keys: [key])
        #expect(result.roster?.ticketKeys == [key])
        #expect(await model.saved(eventId: "ev_1", scope: "event")?.ticketKeys == [key])
    }

    @Test func aPageSayingThereIsMoreWithoutACursorIsAFailedDownload() async {
        let model = rosters()
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(RosterPage(registrations: [registration("r_1")], endCursor: nil, hasNextPage: true, serverTime: first))
        let result = await sync.value
        #expect(result.status == .failed(AppError(.failed)))
        #expect(result.roster == nil, "Una lista a medias no se presenta como completa")
        #expect(await store.load(eventId: "ev_1") == nil)
        #expect(model.downloading(eventId: "ev_1") == nil, "Ni se sigue desde ahí")
        #expect(await gated.log.requests.count == 1)

        // En una actualización, igual: no se aplica nada.
        let downloaded = await downloadTwoPages(model)
        let update = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(RosterPage(registrations: [registration("r_1", status: .cancelled)], endCursor: nil, hasNextPage: true, serverTime: later))
        let failed = await update.value
        #expect(failed.status == .failed(AppError(.failed)))
        #expect(failed.roster == downloaded.roster)
        #expect(await store.load(eventId: "ev_1") == downloaded.roster)
    }

    // MARK: - Revisión del PR #10

    @Test func losingThePermissionWithTheLastPageInTransitSavesNothing() async {
        let model = rosters(pageSize: 10)
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        // `staffMe` contesta: ya no tengo Entrada en ev_1. Luego llega la página que venía en camino.
        await model.keep(only: [])
        await gated.pages.answer(page([registration("r_1")]))
        let result = await sync.value
        #expect(result.status == .noPermission)
        #expect(result.roster == nil)
        #expect(await store.eventIds() == [], "No queda guardada después de perder el permiso")
    }

    @Test func aRemovalDuringTheSaveDoesNotLeaveTheListInMemory() async {
        let slow = SlowSaveStore()
        let model = OfflineRosters(store: slow, session: session, repository: FakeStaffRepository(registrations: [registration("r_1")]))
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await slow.saves.requested()
        // Mientras se escribe: la Entrada lleva más de 24 h vencida, o es el segundo evento de un `keep`.
        let forgetting = Task { await model.forget(["ev_1"]) }
        await settle()
        await slow.saves.answer(true)
        let result = await sync.value
        await forgetting.value
        #expect(result.status == .noPermission)
        #expect(await slow.eventIds() == [])
        #expect(await model.saved(eventId: "ev_1", scope: "event") == nil, "Tampoco queda en memoria")
    }

    @Test func aSaveThatFailsIsReportedAndNothingIsShownAsSaved() async {
        await store.setFailures(save: true)
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        let result = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(result.status == .notSaved)
        #expect(result.roster == nil, "No se dice que hay lista sobre un archivo que no existe")
        #expect(await model.saved(eventId: "ev_1", scope: "event") == nil)

        // Con una lista de antes, se queda esa.
        await store.setFailures(save: false)
        let saved = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        await store.setFailures(save: true)
        let failed = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(failed.status == .notSaved)
        #expect(failed.roster == saved.roster)
    }

    @Test func aListWhoseRemovalFailedIsNotDeliveredToTheSameAccount() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        await store.setFailures(remove: true)
        session.isSignedIn = false
        await model.sessionChanged()
        // Entra la misma cuenta (otra sesión) y el almacén todavía no deja borrar.
        session.isSignedIn = true
        await model.sessionChanged()
        #expect(await model.saved(eventId: "ev_1", scope: "event") == nil, "La lista no sobrevive a la sesión que la bajó")
        #expect(await store.markedForRemoval == ["ev_1"])
        // Cuando el almacén deja, se borra en la siguiente operación.
        await store.setFailures(remove: false)
        _ = await model.saved(eventId: "ev_1", scope: "event")
        #expect(await store.eventIds() == [])
    }

    @Test func aFailedRemovalIsRetriedAtTheNextLaunch() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        await store.setFailures(remove: true)
        await model.forget(["ev_1"])
        #expect(await store.markedForRemoval == ["ev_1"])
        await store.setFailures(remove: false)
        // Otro arranque, con sesión.
        let restarted = rosters()
        await restarted.launched(protectedDataAvailable: true)
        #expect(await store.eventIds() == [])
    }

    @Test func keepOnlyAlsoDropsAHalfDownload() async {
        let model = rosters()
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        await gated.pages.answer(page([registration("r_1"), registration("r_2")], next: "c1", serverTime: first))
        await gated.pages.requested()
        await gated.pages.fail(AppError(.offline))
        _ = await sync.value
        #expect(model.downloading(eventId: "ev_1")?.count == 2)

        await model.keep(only: [])
        #expect(model.downloading(eventId: "ev_1") == nil)
        let again = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        #expect(await gated.log.requests.last?.after == nil, "Empieza desde el principio")
        await gated.pages.answer(page([registration("r_3")]))
        #expect(await again.value.roster?.registrations.map(\.id) == ["r_3"])
    }

    @Test func anErrorThatArrivesWithAnotherSessionIsNotThisOnes() async {
        let model = rosters()
        _ = await downloadTwoPages(model)
        let sync = Task { await model.sync(eventId: "ev_1", scope: "event", keys: []) }
        await gated.pages.requested()
        session.switchAccount()
        await gated.pages.fail(AppError(.offline))
        let result = await sync.value
        #expect(result.status == .sessionChanged)
        #expect(result.roster == nil, "La lista de la otra cuenta no se entrega")
    }

    @Test func aReadThatEndsWithAnotherSessionDeliversNothing() async {
        let slow = GatedRosterStore()
        let model = OfflineRosters(store: slow, session: session, repository: gated, now: { Date(timeIntervalSince1970: 5_000) })
        let reading = Task { await model.saved(eventId: "ev_1", scope: "event") }
        await slow.loads.requested()
        session.switchAccount()
        // La lista era de la cuenta de antes (la misma llave que se pidió): no se entrega a la nueva.
        await slow.loads.answer(StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: [registration("r_1")],
            since: first, syncedAt: first, ticketKeys: []
        ))
        #expect(await reading.value == nil)
    }

    @Test func aListOfOtherPermissionsIsNotDelivered() async {
        let model = rosters()
        _ = await downloadTwoPages(model, scope: "event")
        #expect(await model.saved(eventId: "ev_1", scope: "event") != nil)
        #expect(await model.saved(eventId: "ev_1", scope: "session:se_1") == nil, "Bajada con Entrada en todo el evento")
        #expect(await store.eventIds() == ["ev_1"], "No se borra: la siguiente sincronización la reemplaza")
    }

    @Test func aListOfOtherPermissionsReadFromTheFileIsNotDelivered() async {
        await _ = store.save(StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: [registration("r_1")],
            since: first, syncedAt: first, ticketKeys: []
        ))
        // Otra instancia, sin la copia en memoria: lee el archivo.
        let model = rosters()
        #expect(await model.saved(eventId: "ev_1", scope: "session:se_1") == nil)
        #expect(await model.saved(eventId: "ev_1", scope: "event") != nil)
    }

    @Test func aFailedForgetIsRetriedInTheNextOperation() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        await store.setFailures(remove: true)
        await model.forget(["ev_1"])
        #expect(await store.markedForRemoval == ["ev_1"])
        await store.setFailures(remove: false)
        _ = await model.saved(eventId: "ev_2", scope: "event")
        #expect(await store.eventIds() == [], "Con sesión, sin esperar a otro arranque")
    }

    @Test func everyChangeToWhatIsSavedIsSignaled() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        #expect(model.version(of: "ev_1") == 0)
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(model.version(of: "ev_1") == 1, "Guardada")
        _ = await model.sync(eventId: "ev_2", scope: "event", keys: [])
        #expect(model.version(of: "ev_1") == 1, "Otro evento no cuenta")
        await model.keep(only: ["ev_2"])
        #expect(model.version(of: "ev_1") == 2, "Borrada")
    }

    @Test func forgetRemovesOnlyThoseEvents() async {
        let model = rosters(FakeStaffRepository(registrations: [registration("r_1")]))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        _ = await model.sync(eventId: "ev_2", scope: "event", keys: [])
        await model.forget(["ev_1"])
        #expect(await store.eventIds() == ["ev_2"])
    }
}
