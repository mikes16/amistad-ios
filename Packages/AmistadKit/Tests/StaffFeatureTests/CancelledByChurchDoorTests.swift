import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

/// Cobrar en puerta un apartado de una función o un evento que la iglesia canceló: la API contesta `not_payable` con
/// saldo 0 (respuestas reales del paso 9b, `Responses/Real/StaffRecordPayment.funcion-cancelada` y `.evento-cancelado`,
/// antes de que el worker cancele el registro). Se dice «Se canceló; no debe nada» y no se ofrece reintentar; un cobro
/// sin confirmar guardado para ese registro se resuelve como no cobrable y se dice que hubo un intento.
@MainActor
@Suite("Servidores: cobrar lo que la iglesia canceló")
struct CancelledByChurchDoorTests {
    let session = FakeStaffSession()
    let pending = registration("r_2", "Laura Méndez", status: .pendingPayment, payment: .pending, due: 25000, sessionId: "se_6")
    let me = ProfileBox(profile([staffEvent("ev_1", grants: [grant(.boxOffice, sessionId: "se_6")])]))

    /// Un cobro de 250 a ese registro, sin confirmar, guardado antes (por esta versión o por la anterior).
    static let unconfirmed = PendingCharge(
        owner: "cuenta-1", eventId: "ev_1", key: KeyMaker.key(7),
        content: .payment(
            PaymentRequest(eventId: "ev_1", registrationId: "r_2", amountCents: 25000, payment: DoorPaymentInput(method: .cash, reference: nil)),
            names: ["Laura Méndez"]
        ),
        sentAt: doorNow.addingTimeInterval(-600), attempts: 1
    )

    func charges(_ store: MemoryPendingChargeStore, answering name: String) throws -> PendingCharges {
        PendingCharges(
            store: store, session: session, repository: try RealBoxOfficeTests.repository(name),
            rosters: OfflineRosters(store: MemoryRosterStore([doorRoster([pending])]), session: session, repository: FakeStaffRepository()),
            now: { doorNow }, makeKey: { KeyMaker.key(9) }
        )
    }

    func model(_ registration: RosterRegistration, charges: PendingCharges) -> CollectPaymentViewModel {
        let me = me
        return CollectPaymentViewModel(
            eventId: "ev_1", registration: registration, charges: charges, session: session, profile: { me.value },
            isOnline: { true }, now: { doorNow }
        )
    }

    @Test(arguments: ["StaffRecordPayment.funcion-cancelada", "StaffRecordPayment.evento-cancelado"])
    func theRealAnswerIsNotPayableWithNothingDue(name: String) async throws {
        let outcome = try await RealBoxOfficeTests.repository(name).recordPayment(RealBoxOfficeTests.payment, idempotencyKey: UUID())
        #expect(outcome == .refused(PaymentRefusal(
            reason: .notPayable, balanceDueCents: 0, message: "Este registro ya no recibe pagos (cancelado o cerrado)."
        )))
    }

    @Test func chargingItSaysItWasCancelledAndOffersNoRetry() async throws {
        let store = MemoryPendingChargeStore()
        let model = model(pending, charges: try charges(store, answering: "StaffRecordPayment.funcion-cancelada"))
        await model.open()
        await model.pay()
        #expect(model.problem == "Se canceló; no debe nada.")
        #expect(model.cannotPay, "Solo queda cerrar")
        #expect(model.pending == nil)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none, "Con respuesta, no queda nada sin confirmar")
        await model.pay()
        #expect(model.problem == "Se canceló; no debe nada.", "No se manda otro")
    }

    @Test func anUnconfirmedChargeForItIsResolvedAsNotCollectableAndSaysThereWasAnAttempt() async throws {
        let store = MemoryPendingChargeStore([Self.unconfirmed])
        let model = model(pending, charges: try charges(store, answering: "StaffRecordPayment.funcion-cancelada"))
        await model.open()
        guard case .unconfirmed = model.pending else {
            Issue.record("Se ve el cobro sin confirmar")
            return
        }
        await model.review()
        #expect(model.pending == nil, "Se resolvió: la API contestó")
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(model.problem == "El cobro que estaba sin confirmar no se registró: Se canceló; no debe nada. Si recibiste ese dinero, devuélvelo.")
        #expect(model.cannotPay)
    }

    @Test func fromAnotherScreenItAlsoSaysThereWasAnAttempt() async throws {
        let store = MemoryPendingChargeStore([Self.unconfirmed])
        let other = registration("r_3", "Pedro Páramo", status: .pendingPayment, payment: .pending, due: 10000, sessionId: "se_6")
        let model = model(other, charges: try charges(store, answering: "StaffRecordPayment.evento-cancelado"))
        await model.open()
        await model.review()
        #expect(model.notice == "El cobro que estaba sin confirmar no se registró: Se canceló; no debe nada. Si recibiste ese dinero, devuélvelo. Ya puedes cobrar aquí.")
        #expect(model.problem == nil)
        #expect(model.canEdit, "Y sigue el cobro de este registro")
    }

    func charges(_ store: MemoryPendingChargeStore, outcome: PaymentOutcome, lists: MemoryRosterStore? = nil) -> PendingCharges {
        PendingCharges(
            store: store, session: session, repository: ScriptedBoxOffice(outcome: outcome),
            rosters: OfflineRosters(store: lists ?? MemoryRosterStore([doorRoster([pending])]), session: session, repository: FakeStaffRepository()),
            now: { doorNow }, makeKey: { KeyMaker.key(9) }
        )
    }

    /// `not_payable` con saldo: la API también lo contesta, por ejemplo, para un registro en lista de espera.
    static let notPayableWithBalance = PaymentOutcome.refused(PaymentRefusal(
        reason: .notPayable, balanceDueCents: 25000, message: "Este registro ya no recibe pagos (cancelado o cerrado)."
    ))

    @Test func notPayableWithABalanceDoesNotSayItWasCancelled() async {
        let model = model(pending, charges: charges(MemoryPendingChargeStore(), outcome: Self.notPayableWithBalance))
        await model.open()
        await model.pay()
        #expect(model.problem == "Este registro no recibe pagos.")
        #expect(model.cannotPay, "Solo queda cerrar")

        let reviewed = self.model(pending, charges: charges(MemoryPendingChargeStore([Self.unconfirmed]), outcome: Self.notPayableWithBalance))
        await reviewed.open()
        await reviewed.review()
        #expect(reviewed.problem == "El cobro que estaba sin confirmar no se registró: Este registro no recibe pagos. Si recibiste ese dinero, devuélvelo.")
    }

    /// Lo que contestaría la API si el cobro sí quedó y el registro se canceló después.
    static let recordedThenCancelled = PaymentOutcome.recorded(PaymentRecorded(
        registrationId: "r_2", status: .cancelled, totalCents: 25000, amountPaidCents: 25000, balanceDueCents: 0,
        payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow)
    ))

    @Test func aChargeThatWasRecordedOnARegistrationCancelledAfterwardSaysSo() async {
        let model = model(pending, charges: charges(MemoryPendingChargeStore([Self.unconfirmed]), outcome: Self.recordedThenCancelled))
        await model.open()
        await model.review()
        #expect(model.summary == "El cobro sí quedó registrado, pero después se canceló el registro: ese dinero se devuelve.")
        #expect(model.resultTitle == "Cancelado")
        #expect(!model.isPaid, "No se ofrece marcar la entrada")

        let other = registration("r_3", "Pedro Páramo", status: .pendingPayment, payment: .pending, due: 10000, sessionId: "se_6")
        let elsewhere = self.model(other, charges: charges(MemoryPendingChargeStore([Self.unconfirmed]), outcome: Self.recordedThenCancelled))
        await elsewhere.open()
        await elsewhere.review()
        #expect(elsewhere.notice == "El cobro que estaba sin confirmar sí quedó registrado, pero después se canceló el registro: ese dinero se devuelve. Ya puedes cobrar aquí.")
    }

    @Test func aChargeRecordedOnARegistrationCancelledAfterwardTakesItOutOfTheSavedList() async throws {
        // La respuesta trae el estado de hoy (`cancelled`): el registro sale de la lista guardada, como al aplicar
        // cambios; no se queda como cancelado ni como pagado.
        let lists = MemoryRosterStore([doorRoster([doorRegistration("r_1"), pending])])
        let model = model(pending, charges: charges(MemoryPendingChargeStore([Self.unconfirmed]), outcome: Self.recordedThenCancelled, lists: lists))
        await model.open()
        await model.review()
        let list = try #require(await lists.load(eventId: "ev_1"))
        #expect(list.registrations.map(\.id) == ["r_1"])
    }

    @Test func withoutAnAnswerTheUnconfirmedChargeStays() async throws {
        // Lo guardado (también por la versión anterior) no se borra sin respuesta del servidor.
        let store = MemoryPendingChargeStore([Self.unconfirmed])
        let charges = PendingCharges(
            store: store, session: session, repository: ScriptedBoxOffice(error: AppError(.offline)),
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            now: { doorNow }
        )
        let model = model(pending, charges: charges)
        await model.open()
        await model.review()
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") != .none)
        guard case .unconfirmed = model.pending else {
            Issue.record("Sigue sin confirmar")
            return
        }
    }
}

/// Taquilla que siempre contesta igual al cobrar (`outcome`), o falla con `error`.
private struct ScriptedBoxOffice: BoxOfficeRepository {
    var error = AppError(.offline)
    var outcome: PaymentOutcome?

    func quote(_ request: BoxOfficeRequest, expectedTotalCents: Int?) async throws -> BoxOfficeQuoteOutcome { throw error }
    func sell(_ request: BoxOfficeRequest, expectedTotalCents: Int, payment: DoorPaymentInput, idempotencyKey: UUID) async throws -> BoxOfficeSaleOutcome {
        throw error
    }
    func recordPayment(_ request: PaymentRequest, idempotencyKey: UUID) async throws -> PaymentOutcome {
        if let outcome { return outcome }
        throw error
    }
    func charge(eventId: String, key: UUID) async throws -> DoorCharge? { throw error }
}
