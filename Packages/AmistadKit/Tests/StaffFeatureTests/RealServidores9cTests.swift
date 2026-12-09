@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Las respuestas reales de la API local (rama de taquilla y equipo, con su último cierre) para lo que el 9c cambió o
/// estrenó en Servidores, por el repositorio real: lo que la app entiende de cada una.
@Suite("Servidores: las respuestas reales del 9c")
struct RealServidores9cTests {
    private func repository(_ name: String) throws -> GraphQLStaffRepository {
        try RealBoxOfficeTests.repository(name)
    }

    private static let payment = PaymentRequest(
        eventId: "ev_1", registrationId: "r_1", amountCents: 25000, payment: DoorPaymentInput(method: .terminal, reference: "T-500")
    )

    private func sell(_ name: String) async throws -> BoxOfficeSaleOutcome {
        try await repository("StaffBoxOfficeSale.\(name)").sell(
            RealBoxOfficeTests.request, expectedTotalCents: 25000, payment: DoorPaymentInput(method: .cash, reference: nil), idempotencyKey: UUID()
        )
    }

    private func pay(_ name: String) async throws -> PaymentOutcome {
        try await repository("StaffRecordPayment.\(name)").recordPayment(Self.payment, idempotencyKey: UUID())
    }

    private func byKey(_ name: String) async throws -> DoorCharge? {
        try await repository("StaffPaymentByKey.\(name)").charge(eventId: "ev_1", key: UUID())
    }

    private func error(_ work: () async throws -> some Any) async -> (any Error)? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error
        }
    }

    // MARK: - El evento y lo que se cobra en puerta

    @Test func theWholeEventWithItsDoorMethodsAndPrices() async throws {
        let event = try await repository("StaffEvent.real").event(id: "ev_1")
        #expect(!event.cancelled)
        #expect(event.doorMethods == [.cash, .terminal])
        #expect(event.doorPrices.map(\.kind) == [.regular, .child])
        #expect(event.doorPrices.map(\.amountCents) == [25000, 15000])
        #expect(event.doorPrices[1].ageMin == 3)
        #expect(event.doorPrices[1].ageMax == 12)
        #expect(event.days.count == 2, "Los dos días, en una consulta")
        #expect(event.sessions.count == 2)

        let cancelled = try await repository("StaffEvent.evento-cancelado").event(id: "ev_2")
        #expect(cancelled.cancelled)

        let day = try await repository("StaffAssignments.puerta").assignments(on: CalendarDay(year: 2026, month: 12, day: 12))
        #expect(day.first?.doorMethods == [.cash, .terminal])
        #expect(day.first?.doorPrices.count == 2)
    }

    @Test func anEventThatDoesNotTakeTheTerminalAtTheDoor() async throws {
        let event = try await repository("StaffEvent.sin-terminal").event(id: "ev_1")
        #expect(event.doorMethods == [.cash], "Tarjeta no cuenta en puerta")
        guard case .refused(let refusal) = try await pay("method_not_allowed") else {
            Issue.record("No aceptado")
            return
        }
        #expect(refusal.reason == .methodNotAllowed)
        #expect(refusal.balanceDueCents == 25000)
        #expect(BoxOfficeText.refusal(refusal) == "Este evento no acepta esa forma de pago en puerta.")
    }

    @Test func aCancelledEventInStaffMe() async throws {
        let me = try await repository("StaffMe.evento-cancelado").me()
        #expect(me.events.map(\.cancelled) == [false, true])
        #expect(me.events.allSatisfy { !$0.grants.isEmpty }, "Los permisos siguen; el evento no se opera")
    }

    // MARK: - Buscar con solo Taquilla

    @Test func searchingWithOnlyBoxOfficeBringsTheMoneyButNotTheTickets() async throws {
        let found = try await repository("StaffSearch.solo-taquilla").search(eventId: "ev_1", query: "Bruno")
        let registration = try #require(found.first)
        #expect(registration.tickets.isEmpty)
        #expect(registration.checkins.isEmpty)
        #expect(registration.credentials.isEmpty)
        #expect(registration.totalCents == 25000)
        #expect(registration.paidCents == 0)
        #expect(registration.amountDueCents == 25000)
        #expect(registration.payBy != nil)
        #expect(registration.attendees.first?.personId != nil)
        // En la lista no dice «sin boleto»: no se sabe.
        #expect(RosterViewModel.row(registration).payment == "Falta pagar $250")
    }

    // MARK: - Vender

    @Test func aSaleAndASimilarOneRightAfter() async throws {
        guard case .sold(let sold) = try await sell("vendida-9c"), case .sold(let similar) = try await sell("parecida") else {
            Issue.record("Vendidas")
            return
        }
        #expect(!sold.limited)
        #expect(sold.similarRecentSale == nil)
        #expect(sold.registration.totalCents == 25000)
        #expect(sold.registration.paidCents == 25000)
        let other = try #require(similar.similarRecentSale)
        #expect(other.registrationId == sold.registration.id, "La de antes")
        #expect(other.totalCents == 25000)
        #expect(!similar.limited)
    }

    @Test func aResendWithoutBoxOfficeOverThatRegistrationIsLimited() async throws {
        guard case .sold(let sale) = try await sell("limited") else {
            Issue.record("Vendida")
            return
        }
        #expect(sale.limited)
        #expect(sale.payment?.amountCents == 25000)
        #expect(sale.tickets.isEmpty)
        #expect(sale.registration.attendees.isEmpty)
        #expect(sale.registration.contactName.isEmpty)
        #expect(sale.registration.status == .confirmed, "El estado de hoy")
    }

    @Test func theSameFolioInLowercaseIsRepeatedOnItsField() async throws {
        let failure = await error { try await sell("folio-minusculas") }
        let rejected = try #require(failure as? StaffRejected)
        #expect(rejected.fields["input.payment.reference"] == "Ese folio ya se registró en otro pago de este evento. Si es otro cobro con el mismo número, agrégale una letra.")
        #expect(ChargeError.classify(rejected) == .answered)
    }

    // MARK: - Cobrar

    @Test func aPaymentBringsTheRegistrationAndItsTickets() async throws {
        guard case .recorded(let recorded) = try await pay("cobrado-9c") else {
            Issue.record("Cobrado")
            return
        }
        #expect(!recorded.limited)
        #expect(recorded.status == .confirmed)
        let registration = try #require(recorded.registration)
        #expect(registration.id == recorded.registrationId)
        #expect(registration.status == .confirmed)
        #expect(registration.paidCents == 25000)
        #expect(recorded.tickets.map(\.status) == [.active])
        #expect(recorded.tickets.allSatisfy { !$0.code.isEmpty })
    }

    @Test func aLimitedPaymentHasNoRegistrationNorTickets() async throws {
        guard case .recorded(let recorded) = try await pay("limited") else {
            Issue.record("Cobrado")
            return
        }
        #expect(recorded.limited)
        #expect(recorded.registration == nil)
        #expect(recorded.tickets.isEmpty)
        #expect(recorded.balanceDueCents == 0)
        #expect(recorded.payment.reference == "T-500")
    }

    @Test func theSameKeyWithOtherDataAndAMethodTheDoorDoesNotTake() async throws {
        let conflict = await error { try await pay("conflicto") }
        #expect(ChargeError.classify(try #require(conflict)) == .keyConflict)
        let method = await error { try await pay("forma-no-aceptada") }
        let rejected = try #require(method as? StaffRejected)
        #expect(rejected.fields["input.method"] == "En puerta solo efectivo o terminal.")
        #expect(ChargeError.classify(rejected) == .answered)
    }

    // MARK: - Preguntar por la llave

    @Test func askingByKey() async throws {
        let sale = try #require(try await byKey("venta"))
        #expect(sale.operation == .sale)
        #expect(!sale.limited)
        #expect(sale.sale?.registration.id == sale.registrationId)
        #expect(sale.recorded == nil)
        let payment = try #require(try await byKey("pago"))
        #expect(payment.operation == .payment)
        #expect(payment.recorded?.registrationId == payment.registrationId)
        #expect(payment.payment?.reference == "T-500")

        // Sin Taquilla sobre ese registro: solo el cobro.
        for name in ["venta-limited", "pago-limited"] {
            let limited = try #require(try await byKey(name))
            #expect(limited.limited)
            #expect(limited.sale == nil)
            #expect(limited.recorded == nil)
            #expect(limited.payment?.amountCents == 25000)
        }
        #expect(try await byKey("ninguno") == nil)

        // Una llave que cobró en el evento y no es mía: un error, nunca `null`.
        let notMine = await error { try await byKey("de-otra-cuenta") }
        #expect(AppError(try #require(notMine)).code == "idempotency_conflict")
    }
}
