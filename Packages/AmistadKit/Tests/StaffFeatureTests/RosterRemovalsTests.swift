@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// La lista por páginas que contesta lo que diga la prueba, en orden; guarda lo que se le pidió.
final class ScriptedRoster: RosterRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var pages: [Result<RosterPage, any Error>]
    private var asked: [Date?] = []

    init(_ pages: [Result<RosterPage, any Error>]) {
        self.pages = pages
    }

    /// El `since` de cada petición, en orden.
    var sinces: [Date?] { lock.withLock { asked } }

    func answer(_ more: Result<RosterPage, any Error>...) {
        lock.withLock { pages += more }
    }

    func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage {
        let next: Result<RosterPage, any Error> = lock.withLock {
            asked.append(since)
            return pages.isEmpty ? .failure(AppError(.offline)) : pages.removeFirst()
        }
        return try next.get()
    }
}

/// Un reloj que no salta, que la prueba adelanta.
final class Ticks: @unchecked Sendable {
    private let lock = NSLock()
    private var instant = ContinuousClock.now
    var now: ContinuousClock.Instant { lock.withLock { instant } }
    func advance(_ duration: Duration) { lock.withLock { instant = instant.advanced(by: duration) } }
}

@MainActor
@Suite("Servidores: lo que sale de la lista y bajarla completa otra vez")
struct RosterRemovalsTests {
    private let session = FakeStaffSession()
    private let store = MemoryRosterStore()
    private let ticks = Ticks()
    private let first = Date(timeIntervalSince1970: 1_000)
    private let later = Date(timeIntervalSince1970: 2_000)

    private func rosters(_ repository: any RosterRepository) -> OfflineRosters {
        let ticks = ticks
        return OfflineRosters(
            store: store, session: session, repository: repository, pageSize: 100, now: { Date(timeIntervalSince1970: 5_000) },
            elapsed: { ticks.now }
        )
    }

    private func removal(_ id: String, _ reason: RosterRemoval.Reason, sessionId: String? = "se_otra") -> RosterRemoval {
        RosterRemoval(
            registrationId: id, reason: reason, sessionId: sessionId,
            tickets: [RosterTicket(id: "t_\(id)", kind: .ticket, status: reason == .outOfScope ? .active : .void, codeHash: "hash-\(id)", attendeeId: nil)]
        )
    }

    private func update(_ registrations: [RosterRegistration], removed: [RosterRemoval] = [], full: Bool = false) -> RosterPage {
        RosterPage(registrations: registrations, endCursor: nil, hasNextPage: false, serverTime: later, removed: removed, fullSyncRequired: full)
    }

    /// Guardada como si se hubiera bajado completa en otra corrida de la app (sin bajada completa reciente).
    private func saved(_ registrations: [RosterRegistration], fingerprint: String? = nil) async {
        _ = await store.save(StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: registrations, since: first,
            syncedAt: first, ticketKeys: [], fingerprint: fingerprint
        ))
    }

    private func door(_ roster: StoredRoster) -> Door {
        Door(rules: doorRules(.singleUse), shift: ScanShift(point: nil, sessionId: nil, day: CalendarDay(doorNow)), grants: [grant(.checkin)], roster: roster, marked: [])
    }

    // MARK: - removed

    @Test func removedIsAppliedAfterTheChangesAndItsReasonIsKeptForTheDoor() async throws {
        await saved([doorRegistration("r_1"), doorRegistration("r_2"), doorRegistration("r_3")])
        let changed = doorRegistration("r_2", people: 2)
        let repository = ScriptedRoster([.success(update(
            [changed, doorRegistration("r_4")],
            // r_2 también salió: se movió entre las dos lecturas; vale `removed`. r_9 no estaba: solo su motivo.
            removed: [removal("r_1", .cancelled), removal("r_3", .outOfScope), removal("r_9", .expired), removal("r_2", .outOfScope)]
        ))])
        let result = await rosters(repository).sync(eventId: "ev_1", scope: "event", keys: [])
        let roster = try #require(result.roster)
        #expect(result.status == .synced)
        #expect(repository.sinces == [first], "Una actualización con `since`")
        #expect(roster.registrations.map(\.id) == ["r_4"])
        #expect(roster.removed.map(\.registrationId) == ["r_1", "r_2", "r_3", "r_9"])
        #expect(roster.since == later)
        #expect(await store.load(eventId: "ev_1") == roster)

        // En la puerta, sin red: por qué no pasa.
        #expect(door(roster).check(signed("hash-r_1"), at: doorNow).verdict
            == .void("Este registro se canceló."))
        #expect(door(roster).check(signed("hash-r_3"), at: doorNow).verdict
            == .wrongPlace("Este registro se cambió a una función que no te toca."))
        #expect(door(roster).check(signed("hash-r_9"), at: doorNow).verdict
            == .void("Este registro venció sin pagarse."))
        #expect(door(roster).check(signed("hash-zz"), at: doorNow).verdict
            == .notInRoster)
    }

    @Test func theSameRemovalTwiceAndOneThatComesBackInTheChanges() async throws {
        await saved([doorRegistration("r_1"), doorRegistration("r_2")])
        let repository = ScriptedRoster([
            .success(update([], removed: [removal("r_1", .outOfScope)])),
            // El margen de 60 s: la misma entrada otra vez.
            .success(update([], removed: [removal("r_1", .outOfScope)])),
            // Lo regresaron a mi función: vale `nodes`.
            .success(update([doorRegistration("r_1")])),
        ])
        let model = rosters(repository)
        let once = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        let twice = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(once.registrations == twice.registrations)
        #expect(once.removed == twice.removed)
        let back = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(back.registrations.map(\.id) == ["r_1", "r_2"])
        #expect(back.removed.isEmpty, "Ya no cuenta como salido")
    }

    // MARK: - fullSyncRequired

    @Test func fullSyncRequiredAppliesNothingAndTheWholeListReplacesTheSavedOneWhenItArrives() async throws {
        await saved([doorRegistration("r_1"), doorRegistration("r_2")])
        let repository = ScriptedRoster([
            .success(update([doorRegistration("r_x")], removed: [removal("r_1", .cancelled)], full: true)),
            .success(RosterPage(registrations: [doorRegistration("r_7")], endCursor: nil, hasNextPage: false, serverTime: later)),
        ])
        let model = rosters(repository)
        let result = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        let roster = try #require(result.roster)
        #expect(repository.sinces == [first, nil], "La actualización, y luego la bajada completa")
        #expect(roster.registrations.map(\.id) == ["r_7"], "Nada de esa respuesta se aplicó: la nueva reemplaza a la guardada")
        #expect(roster.removed.isEmpty)
        #expect(roster.since == later)
        #expect(await store.load(eventId: "ev_1") == roster)
        #expect(!model.needsRenewal(eventId: "ev_1"))
    }

    @Test func ifTheFullDownloadFailsTheSavedListStaysWholeServesTheDoorAndIsTriedAgain() async throws {
        let before = [doorRegistration("r_1"), doorRegistration("r_2")]
        await saved(before)
        let repository = ScriptedRoster([
            .success(update([doorRegistration("r_x")], removed: [removal("r_1", .cancelled)], full: true)),
            .failure(AppError(.offline)),
        ])
        let model = rosters(repository)
        let result = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(result.status == .offline)
        let kept = try #require(result.roster, "La guardada se sigue entregando")
        #expect(kept.registrations == before, "Entera: de la respuesta del aviso no se aplicó nada")
        #expect(kept.since == first, "`since` no avanza")
        #expect(await store.load(eventId: "ev_1")?.registrations == before, "En el teléfono, entera")
        #expect(model.needsRenewal(eventId: "ev_1"))
        #expect(RosterText.notice(roster: kept, status: result.status, isSyncing: false, downloading: nil, renewing: true, at: Date(timeIntervalSince1970: 5_000))
            == RosterNotice(text: "Sin conexión. La lista guardada sigue sirviendo, pero el servidor pidió bajarla completa otra vez: se vuelve a intentar en la siguiente actualización.", isWarning: true))
        // Sin red se escanea con ella.
        #expect(door(kept).check(signed("hash-r_1"), at: doorNow).verdict == .admit)

        // La app se cierra y se abre sin red: sigue ahí.
        let reopened = rosters(ScriptedRoster([.failure(AppError(.offline))]))
        let offline = await reopened.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(offline.roster?.registrations == before)

        // La siguiente vuelve a intentar la bajada completa (sin `since`); si también falla, sigue pendiente.
        repository.answer(.failure(AppError(.offline)))
        let again = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(again.roster?.registrations == before)
        #expect(model.needsRenewal(eventId: "ev_1"))
        // Con red, la siguiente la baja completa y la reemplaza.
        repository.answer(.success(RosterPage(registrations: [doorRegistration("r_7")], endCursor: nil, hasNextPage: false, serverTime: later)))
        let renewed = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(repository.sinces == [first, nil, nil, nil])
        #expect(renewed.registrations.map(\.id) == ["r_7"])
        #expect(await store.load(eventId: "ev_1") == renewed)
        #expect(!model.needsRenewal(eventId: "ev_1"))
    }

    @Test func rightAfterAFullDownloadTheNoticeDoesNotDownloadItAgainUntilSeventySeconds() async throws {
        let repository = ScriptedRoster([.success(RosterPage(registrations: [doorRegistration("r_1")], endCursor: nil, hasNextPage: false, serverTime: first))])
        let model = rosters(repository)
        let downloaded = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        // El aviso sigue en `true` durante el margen de la API: la recién bajada se queda, sin aplicar nada.
        ticks.advance(.seconds(60))
        repository.answer(.success(update([doorRegistration("r_x")], full: true)))
        let kept = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(kept == downloaded)
        #expect(repository.sinces == [nil, first])
        // Pasados 70 s, otra vez: ahora sí se baja completa.
        ticks.advance(.seconds(11))
        repository.answer(
            .success(update([], full: true)),
            .success(RosterPage(registrations: [doorRegistration("r_2")], endCursor: nil, hasNextPage: false, serverTime: later))
        )
        let again = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(again.registrations.map(\.id) == ["r_2"])
        #expect(repository.sinces == [nil, first, first, nil])
        #expect(OfflineRosters.settleAfterFull == .seconds(70))
    }

    @Test func otherCheckinPermissionsInStaffMeDownloadItWholeNextTime() async throws {
        let repository = ScriptedRoster([.success(RosterPage(registrations: [doorRegistration("r_1")], endCursor: nil, hasNextPage: false, serverTime: first))])
        let model = rosters(repository)
        await model.permissionsAnswered(["ev_1": "g_1"])
        let downloaded = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(downloaded.fingerprint == "g_1")
        ticks.advance(.seconds(120))
        // Los mismos permisos: solo lo que cambió.
        await model.permissionsAnswered(["ev_1": "g_1"])
        repository.answer(.success(update([])))
        _ = await model.sync(eventId: "ev_1", scope: "event", keys: [])
        #expect(repository.sinces == [nil, first])
        // Otro permiso de Entrada (otro id, aunque el alcance sea el mismo): completa.
        await model.permissionsAnswered(["ev_1": "g_2"])
        repository.answer(.success(RosterPage(registrations: [doorRegistration("r_2")], endCursor: nil, hasNextPage: false, serverTime: later)))
        let whole = try #require(await model.sync(eventId: "ev_1", scope: "event", keys: []).roster)
        #expect(repository.sinces.last == .some(nil))
        #expect(whole.fingerprint == "g_2")
    }

    // MARK: - Lo que se guarda y lo que llega

    @Test func removalsFingerprintAndMoneyFieldsSurviveTheFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosters-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = StaffFeature.rosterStore(directory: directory)
        let paidBy = Date(timeIntervalSince1970: 1_797_100_000.123)
        let registration = RosterRegistration(
            id: "r_1", status: .pendingPayment, sessionId: "se_6", contactName: "Laura", phoneLast4: nil, paymentState: .pending,
            amountDueCents: 10000, attendees: [RosterAttendee(id: "a_1", name: "Laura", isActive: true, personId: "p_1")],
            tickets: [], checkins: [], credentials: [], totalCents: 25000, paidCents: 15000, payBy: paidBy
        )
        let roster = StoredRoster(
            eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: [registration], since: first, syncedAt: later,
            ticketKeys: [], removed: [removal("r_9", .outOfScope)], fingerprint: "g_1"
        )
        #expect(await files.save(roster))
        #expect(await files.load(eventId: "ev_1") == roster)
    }

    @Test func theRealRemovalsAndTheRealFullSyncNotice() throws {
        let removed = try GraphQLClient.decode(StaffRosterResponse.self, from: real("StaffRoster.removidos"), status: 200).toDomain()
        #expect(!removed.fullSyncRequired)
        #expect(removed.removed.map(\.reason) == [.cancelled, .outOfScope])
        #expect(removed.registrations.map(\.status) == [.cancelled], "Lo cancelado también llega en `nodes`")
        let again = try GraphQLClient.decode(StaffRosterResponse.self, from: real("StaffRoster.completa-otra-vez"), status: 200).toDomain()
        #expect(again.fullSyncRequired, "Me ampliaron la Entrada")
        #expect(again.removed.isEmpty)
        let whole = try GraphQLClient.decode(StaffRosterResponse.self, from: real("StaffRoster.completa-9c"), status: 200).toDomain()
        #expect(!whole.fullSyncRequired)
        #expect(whole.registrations.first?.totalCents == 25000)
        #expect(whole.registrations.first?.paidCents == 0)
        #expect(whole.registrations.first?.payBy != nil)
        #expect(whole.registrations.first?.attendees.first?.personId != nil)
    }
}
