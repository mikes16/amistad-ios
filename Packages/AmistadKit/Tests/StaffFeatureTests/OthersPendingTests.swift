import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

private let day: TimeInterval = 24 * 60 * 60

/// Lo que otra cuenta dejó pendiente en este teléfono: pasados 30 días sin que entre, quien tenga sesión lo descarta a
/// mano; nunca solo, y con la hora que no va hacia atrás.
@MainActor
@Suite("Servidores: lo pendiente de otra cuenta")
struct OthersPendingTests {
    let session = FakeStaffSession()
    let clock = Clock(doorNow)
    let presence = MemoryAccountPresence()
    let scanStore: MemoryScanStore
    let chargeStore: MemoryPendingChargeStore
    let scans: ScanQueue
    let charges: PendingCharges
    let model: OthersPendingViewModel

    /// `cuenta-1` deja dos entradas sin subir y un cobro sin confirmar; luego entra `cuenta-2`.
    init() async {
        scanStore = MemoryScanStore([
            StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [doorScan(1, at: doorNow), doorScan(2, at: doorNow + 3600)]),
        ])
        chargeStore = MemoryPendingChargeStore([pendingSale(owner: "cuenta-1")])
        scans = ScanQueue(store: scanStore, session: session, repository: FakeStaffRepository(), rosters: nil, deviceId: nil)
        let lists = MemoryRosterStore()
        charges = PendingCharges(
            store: chargeStore, session: session, repository: FakeStaffRepository(),
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository())
        )
        let clock = clock
        model = OthersPendingViewModel(presence: presence, scans: scans, charges: charges, session: session, now: { clock.now })
        await model.refresh()
        session.switchAccount()
    }

    @Test func after30DaysWithoutThatAccountItCanBeDiscardedByHandOnly() async {
        await model.refresh()
        #expect(model.discardable == nil, "Recién se fue: espera a su cuenta")
        clock.now = doorNow + 29 * day
        await model.refresh()
        #expect(model.discardable == nil)

        clock.now = doorNow + 30 * day
        await model.refresh()
        let discardable = try? #require(model.discardable)
        #expect(discardable?.owners == ["cuenta-1"])
        #expect(discardable?.items.scans == 2)
        #expect(discardable?.items.charges == 1)
        // Nunca solo: sigue ahí hasta que alguien lo confirma.
        #expect(await scanStore.contents(owner: "cuenta-1", eventId: "ev_1")?.unsent.count == 2)
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") != .none)

        if let discardable { await model.discard(discardable) }
        #expect(await scanStore.contents(owner: "cuenta-1", eventId: "ev_1") == nil)
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(model.discardable == nil)
    }

    @Test func theConfirmationSaysHowManyFromWhenAndThatTheyWillNotBeUploaded() async throws {
        clock.now = doorNow + 31 * day
        await model.refresh()
        let discardable = try #require(model.discardable)
        let text = OthersPendingViewModel.confirmation(discardable)
        #expect(text.contains("2 entradas sin subir y 1 cobro sin confirmar de otra cuenta"))
        #expect(text.contains("desde hace más de 30 días"))
        #expect(text.contains("no se van a subir"))
        let sale = Fmt.shortDate(CalendarDay(pendingSale().sentAt))
        let lastScan = Fmt.shortDate(CalendarDay(doorNow + 3600))
        #expect(text.contains("(del \(sale) al \(lastScan))"), "\(text)")
    }

    @Test func movingTheClockBackDoesNotBringTheDeadlineCloser() async {
        // Con la otra cuenta en el teléfono a los 10 días, la hora más tarde que se vio es esa.
        clock.now = doorNow + 10 * day
        await model.refresh()
        clock.now = doorNow - 400 * day
        await model.refresh()
        #expect(model.discardable == nil)
        // Ni la reinicia: a los 30 días de verdad, ya se puede.
        clock.now = doorNow + 30 * day
        await model.refresh()
        #expect(model.discardable?.owners == ["cuenta-1"])
    }

    /// Esa cuenta entra con el reloj atrasado y luego se corrige: su entrada no queda anotada en el pasado (si quedara,
    /// parecería que lleva meses sin entrar).
    @Test func anAccountThatEntersWithTheClockBackIsNotNotedInThePast() async {
        clock.now = doorNow + 10 * day
        await model.refresh()
        session.account = "cuenta-1"
        clock.now = doorNow - 400 * day
        await model.refresh()
        session.switchAccount()
        clock.now = doorNow + 15 * day
        await model.refresh()
        #expect(model.discardable == nil, "Entró hace 5 días")
    }

    /// Lo de la cuenta con sesión nunca se descarta, aunque se pida.
    @Test func theAccountWithASessionKeepsItsOwn() async {
        session.account = "cuenta-1"
        #expect(await scans.discardOthers(["cuenta-1"]) == 0)
        #expect(await charges.discardOthers(["cuenta-1"]) == 0)
        #expect(await scanStore.contents(owner: "cuenta-1", eventId: "ev_1")?.unsent.count == 2)
        #expect(await chargeStore.contents(owner: "cuenta-1", eventId: "ev_1") != .none)
    }

    @Test func ifThatAccountComesBackTheCountStartsAgainAndItsOwnIsNeverDiscarded() async {
        clock.now = doorNow + 20 * day
        session.account = "cuenta-1"
        await model.refresh()
        #expect(model.discardable == nil, "Es la cuenta con sesión: lo suyo no se descarta")
        session.switchAccount()
        clock.now = doorNow + 45 * day
        await model.refresh()
        #expect(model.discardable == nil, "Entró a los 20 días: faltan 5")
        clock.now = doorNow + 50 * day
        await model.refresh()
        #expect(model.discardable != nil)
    }

    @Test func withoutASessionNothingIsOffered() async {
        clock.now = doorNow + 40 * day
        await session.signOut()
        await model.refresh()
        #expect(model.discardable == nil)
    }

    @Test func theFileStoreKnowsWhoseChargesItHas() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("owners-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StaffFeature.chargeStore(directory: directory)
        #expect(await store.save(pendingSale(owner: "cuenta-1", eventId: "0190-ab-cd")))
        #expect(await store.save(pendingSale(owner: "otra cuenta-ñ", eventId: "ev_2")))
        #expect(await store.owners() == ["cuenta-1", "otra cuenta-ñ"])
    }
}
