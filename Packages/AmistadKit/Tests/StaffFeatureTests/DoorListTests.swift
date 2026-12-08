import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Lo que la taquilla anota en la lista guardada: el registro vendido y el pago cobrado, y el registro de la lista con
/// «Cobrar».
@MainActor
@Suite("Servidores: la taquilla y la lista guardada")
struct DoorListTests {
    let session = FakeStaffSession()

    func rosters(_ store: MemoryRosterStore) -> OfflineRosters {
        OfflineRosters(store: store, session: session, repository: FakeStaffRepository())
    }

    @Test func aSoldRegistrationEntersTheListAndReplacesOneWithItsId() async throws {
        let store = MemoryRosterStore([doorRoster([doorRegistration("r_1")])])
        let rosters = rosters(store)
        let sold = doorRegistration("r_9", people: 2)
        await rosters.insert(sold, eventId: "ev_1")
        var saved = try #require(await store.load(eventId: "ev_1"))
        #expect(saved.registrations.map(\.id) == ["r_1", "r_9"])
        #expect(saved.since == doorRoster([]).since, "No cambia desde cuándo pedir cambios")
        // Otra vez el mismo (la respuesta repetida de la llave): no se duplica.
        await rosters.insert(sold, eventId: "ev_1")
        saved = try #require(await store.load(eventId: "ev_1"))
        #expect(saved.registrations.map(\.id) == ["r_1", "r_9"])
    }

    @Test func aPaymentLeavesTheRegistrationAsTheAPISaid() async throws {
        let owing = doorRegistration("r_2", status: .pendingPayment, due: 25000)
        let store = MemoryRosterStore([doorRoster([doorRegistration("r_1"), owing])])
        let rosters = rosters(store)
        await rosters.paid(PaymentRecorded(
            registrationId: "r_2", status: .pendingPayment, totalCents: 50000, amountPaidCents: 35000, balanceDueCents: 15000,
            payment: DoorPayment(id: "p", method: .cash, amountCents: 10000, reference: nil, createdAt: doorNow)
        ), eventId: "ev_1")
        var saved = try #require(await store.load(eventId: "ev_1")).registrations.first { $0.id == "r_2" }
        #expect(saved?.amountDueCents == 15000)
        #expect(saved?.paymentState == .pending)
        await rosters.paid(PaymentRecorded(
            registrationId: "r_2", status: .confirmed, totalCents: 50000, amountPaidCents: 50000, balanceDueCents: 0,
            payment: DoorPayment(id: "p2", method: .terminal, amountCents: 15000, reference: "T-1", createdAt: doorNow)
        ), eventId: "ev_1")
        saved = try #require(await store.load(eventId: "ev_1")).registrations.first { $0.id == "r_2" }
        #expect(saved?.status == .confirmed)
        #expect(saved?.paymentState == .paid)
        #expect(saved?.amountDueCents == 0)
        #expect(try #require(await store.load(eventId: "ev_1")).registrations.first { $0.id == "r_1" } == doorRegistration("r_1"), "Los demás, igual")
    }

    @Test func notInTheListOfAnotherAccountNorWithoutSession() async throws {
        let store = MemoryRosterStore([doorRoster([doorRegistration("r_1")])])
        let rosters = rosters(store)
        session.switchAccount()
        await rosters.insert(doorRegistration("r_9"), eventId: "ev_1")
        session.isSignedIn = false
        await rosters.insert(doorRegistration("r_8"), eventId: "ev_1")
        #expect(await store.load(eventId: "ev_1")?.registrations.map(\.id) != ["r_1", "r_8", "r_9"])
        #expect(await store.load(eventId: "ev_1")?.registrations.contains { $0.id == "r_9" || $0.id == "r_8" } != true)
    }

    @Test func aRegistrationOfTheListOffersToCollectOnlyIfItOwesAndICan() async {
        let owing = doorRegistration("r_2", status: .pendingPayment, due: 25000)
        let can = CallCount()
        let entry = RosterEntryViewModel(registration: owing, canCollect: { can.value > 0 })
        #expect(entry.collectCents == nil, "Sin Taquilla o sin red")
        can.value = 1
        #expect(entry.collectCents == 25000)
        #expect(RosterEntryViewModel(registration: doorRegistration("r_1"), canCollect: { true }).collectCents == nil, "Pagado")
    }

    @Test func aRegistrationOfTheListIsReadAgainWhenItChanges() async {
        let owing = doorRegistration("r_2", status: .pendingPayment, due: 25000)
        let paid = doorRegistration("r_2")
        let entry = RosterEntryViewModel(registration: owing, canCollect: { true }, latest: { paid })
        await entry.refresh()
        #expect(entry.registration == paid)
        #expect(entry.collectCents == nil)
        #expect(entry.payment == "Pagado")
        // Uno que ya no está en la lista se queda como estaba.
        let gone = RosterEntryViewModel(registration: owing, latest: { nil })
        await gone.refresh()
        #expect(gone.registration == owing)
    }
}
