@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Taquilla que contesta lo que diga la prueba, en orden: cada envío (`send`) y cada pregunta por la llave (`charge`).
/// Anota lo que se mandó (con su `input` tal cual) y por qué llave se preguntó.
final class ScriptedDoor: BoxOfficeRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Result<ChargeAnswer, any Error>]
    private var lookups: [Result<DoorCharge?, any Error>]
    private(set) var sent: [(key: UUID, input: String?)] = []
    private(set) var asked: [UUID] = []

    init(sends answers: [Result<ChargeAnswer, any Error>] = [], lookups: [Result<DoorCharge?, any Error>] = []) {
        self.answers = answers
        self.lookups = lookups
    }

    var sends: [(key: UUID, input: String?)] { lock.withLock { sent } }
    var questions: [UUID] { lock.withLock { asked } }

    func quote(_ request: BoxOfficeRequest, expectedTotalCents: Int?) async throws -> BoxOfficeQuoteOutcome { throw AppError(.offline) }
    func sell(_ request: BoxOfficeRequest, expectedTotalCents: Int, payment: DoorPaymentInput, idempotencyKey: UUID) async throws -> BoxOfficeSaleOutcome {
        throw AppError(.offline)
    }
    func recordPayment(_ request: PaymentRequest, idempotencyKey: UUID) async throws -> PaymentOutcome { throw AppError(.offline) }

    func send(_ content: PendingCharge.Content, sentInput: String?, idempotencyKey: UUID) async throws -> ChargeAnswer {
        let next: Result<ChargeAnswer, any Error> = lock.withLock {
            sent.append((idempotencyKey, sentInput))
            return answers.isEmpty ? .failure(AppError(.offline)) : answers.removeFirst()
        }
        return try next.get()
    }

    func charge(eventId: String, key: UUID) async throws -> DoorCharge? {
        let next: Result<DoorCharge?, any Error> = lock.withLock {
            asked.append(key)
            return lookups.isEmpty ? .failure(AppError(.offline)) : lookups.removeFirst()
        }
        return try next.get()
    }
}

/// Las esperas que se pidieron (no se espera de verdad).
final class Sleeps: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [Duration] = []
    var asked: [Duration] { lock.withLock { all } }
    func add(_ duration: Duration) { lock.withLock { all.append(duration) } }
}

@MainActor
@Suite("Servidores: un cobro en puerta nunca queda en duda")
struct DoorChargeProtocolTests {
    let session = FakeStaffSession()
    let pendingRegistration = registration("r_2", "Laura Méndez", status: .pendingPayment, payment: .pending, due: 25000, sessionId: "se_6")
    let lists: MemoryRosterStore
    let sleeps = Sleeps()

    init() {
        lists = MemoryRosterStore([doorRoster([doorRegistration("r_1"), pendingRegistration])])
    }

    static let payment = PendingCharge.Content.payment(
        PaymentRequest(eventId: "ev_1", registrationId: "r_2", amountCents: 25000, payment: DoorPaymentInput(method: .cash, reference: nil)),
        names: ["Laura Méndez"]
    )
    static let sale = PendingCharge.Content.sale(
        BoxOfficeRequest(eventId: "ev_1", sessionId: "se_6", people: [WalkIn(name: "Karla Ibarra")]),
        expectedTotalCents: 35000,
        payment: DoorPaymentInput(method: .cash, reference: nil)
    )

    /// Uno que salió una vez y no tuvo respuesta.
    static func unconfirmed(_ content: PendingCharge.Content = payment, keyConflict: Bool = false) -> PendingCharge {
        PendingCharge(owner: "cuenta-1", eventId: "ev_1", key: KeyMaker.key(7), content: content, sentAt: doorNow, attempts: 1, keyConflict: keyConflict)
    }

    func charges(_ store: MemoryPendingChargeStore, _ door: any BoxOfficeRepository) -> PendingCharges {
        let sleeps = sleeps
        return PendingCharges(
            store: store, session: session, repository: door,
            rosters: OfflineRosters(store: lists, session: session, repository: FakeStaffRepository()),
            now: { doorNow }, makeKey: { KeyMaker.key(9) }, sleep: { sleeps.add($0) }
        )
    }

    /// El pago de r_2 como lo contesta la API, con su registro y sus boletos.
    static func recorded(limited: Bool = false, status: RegistrationStatus = .confirmed) -> PaymentRecorded {
        let listed = limited ? nil : RosterRegistration(
            id: "r_2", status: status, sessionId: "se_6", contactName: "Laura Méndez", phoneLast4: nil, paymentState: .paid,
            amountDueCents: 0, attendees: [RosterAttendee(id: "r_2_a0", name: "Laura Méndez", isActive: true)],
            tickets: [RosterTicket(id: "t_r_2", kind: .ticket, status: .active, codeHash: "hash-r_2", attendeeId: nil)],
            checkins: [], credentials: [], totalCents: 25000, paidCents: 25000, payBy: nil
        )
        return PaymentRecorded(
            registrationId: "r_2", status: status, totalCents: 25000, amountPaidCents: 25000, balanceDueCents: 0,
            payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow),
            registration: listed,
            tickets: limited ? [] : [SoldTicket(id: "t_r_2", kind: .ticket, status: .active, attendeeId: nil, codeHash: "hash-r_2", code: "AMS1.k.r_2")],
            limited: limited
        )
    }

    static func found(_ recorded: PaymentRecorded? = recorded(), limited: Bool = false, registrationId: String = "r_2") -> DoorCharge {
        DoorCharge(
            operation: .payment, registrationId: registrationId,
            payment: DoorPayment(id: "pay_1", method: .cash, amountCents: 25000, reference: nil, createdAt: doorNow),
            limited: limited, recorded: limited ? nil : recorded
        )
    }

    func listed(_ id: String) async -> RosterRegistration? {
        await lists.load(eventId: "ev_1")?.registrations.first { $0.id == id }
    }

    // MARK: - Qué significa cada respuesta

    @Test func onTheFirstSendARefusalMeansItWasNotChargedWithoutAsking() async {
        let store = MemoryPendingChargeStore()
        let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: "permission_denied"))])
        let outcome = await charges(store, door).start(Self.payment, eventId: "ev_1")
        guard case .rejected = outcome else {
            Issue.record("No cobró: \(outcome)")
            return
        }
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(door.questions.isEmpty, "El primer envío no tiene un anterior del que dudar")
    }

    @Test(arguments: ["permission_denied", "not_found", "validation_failed", "validation_failed sin fields"])
    func onAResendARefusalIsConfirmedByAskingTheKey(code: String) async throws {
        // Un reenvío exacto que dice que no cobró: aun así se pregunta antes de descartar. `validation_failed` sin
        // `fields` de la entrada ni siquiera dice eso.
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let error: any Error = switch code {
        case "validation_failed": StaffRejected(message: "Revisa los datos.", fields: ["input.amount": "Revisa el monto."])
        case "validation_failed sin fields": AppError(.failed, code: "validation_failed")
        default: AppError(.failed, code: code)
        }
        let door = ScriptedDoor(sends: [.failure(error)], lookups: [.success(Self.found())])
        let outcome = await charges(store, door).review(eventId: "ev_1")
        guard case .recorded(let recorded) = outcome else {
            Issue.record("Cobró, según la llave: \(outcome)")
            return
        }
        #expect(recorded.registrationId == "r_2")
        #expect(door.questions == [KeyMaker.key(7)])
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
    }

    @Test func aNullIsOnlyFinalAfterWaitingFromTheEndOfTheLastSend() async {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: "permission_denied"))], lookups: [.success(nil), .success(nil)])
        let outcome = await charges(store, door).review(eventId: "ev_1")
        guard case .notCharged = outcome else {
            Issue.record("Pasado el plazo, no cobró: \(outcome)")
            return
        }
        #expect(sleeps.asked == [.seconds(30)], "Los 15 s del tope de la API y un margen, desde que terminó el envío")
        #expect(door.questions.count == 2, "Se pregunta otra vez después de esperar")
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(BoxOfficeText.resolved(outcome)?.contains("no tiene ningún cobro con su llave") == true)
    }

    @Test func aChargeThatAppearsAfterWaitingIsCharged() async {
        // El envío anterior todavía se estaba guardando: a los 30 s ya está.
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: "not_found"))], lookups: [.success(nil), .success(Self.found())])
        let outcome = await charges(store, door).review(eventId: "ev_1")
        guard case .recorded = outcome else {
            Issue.record("Cobró: \(outcome)")
            return
        }
        #expect(sleeps.asked == [.seconds(30)])
    }

    @Test func permissionDeniedWhenAskingCountsAsNull() async {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(
            sends: [.failure(AppError(.failed, code: "permission_denied"))],
            lookups: [.failure(AppError(.failed, code: "permission_denied")), .failure(AppError(.failed, code: "permission_denied"))]
        )
        let outcome = await charges(store, door).review(eventId: "ev_1")
        guard case .notCharged = outcome else {
            Issue.record("Sin Taquilla ni cobro mío con esa llave: \(outcome)")
            return
        }
    }

    @Test func askingWithoutAnAnswerKeepsThePending() async {
        let charge = Self.unconfirmed()
        let store = MemoryPendingChargeStore([charge])
        let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: "permission_denied"))], lookups: [.failure(AppError(.offline))])
        let charges = charges(store, door)
        #expect(await charges.review(eventId: "ev_1").isUnknown)
        #expect(sleeps.asked.isEmpty)
        guard case .unconfirmed = charges.state(eventId: "ev_1") else {
            Issue.record("Sigue sin confirmar")
            return
        }
    }

    @Test(arguments: ["busy", "idempotency_in_progress"])
    func busyOrInProgressIsNoAnswerAndTheSameKeyIsSentAgain(code: String) async {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: code)), .success(.payment(.recorded(Self.recorded())))])
        let charges = charges(store, door)
        #expect(await charges.review(eventId: "ev_1").isUnknown)
        #expect(door.questions.isEmpty)
        #expect(await charges.review(eventId: "ev_1").isRecorded)
        #expect(door.sends.map(\.key) == [KeyMaker.key(7), KeyMaker.key(7)])
    }

    @Test(arguments: [
        AppError(.maintenance, code: "maintenance"), AppError(.updateRequired, code: "update_required"),
        AppError(.failed, code: "rate_limited"), AppError(.unauthenticated, code: "unauthenticated"),
        AppError(.failed, code: "internal_error"), AppError(.failed, code: "unknown_operation"),
        AppError(.failed, code: "invalid_operation"), AppError(.offline),
    ])
    func onAResendAnythingElseSaysNothingAndThePendingStays(error: AppError) async {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(sends: [.failure(error)])
        let charges = charges(store, door)
        #expect(await charges.review(eventId: "ev_1").isUnknown)
        #expect(door.questions.isEmpty)
        guard case .charge = await store.contents(owner: "cuenta-1", eventId: "ev_1") else {
            Issue.record("\(error.code ?? "offline"): se queda guardado")
            return
        }
    }

    @Test func aConflictIsNeverDiscardedAndTheNextReviewAsksDirectly() async throws {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(
            sends: [.failure(AppError(.failed, code: "idempotency_conflict"))],
            lookups: [.failure(AppError(.offline)), .success(Self.found())]
        )
        let charges = charges(store, door)
        #expect(await charges.review(eventId: "ev_1").isUnknown, "Preguntar no tuvo respuesta: no se sabe")
        guard case .charge(let saved) = await store.contents(owner: "cuenta-1", eventId: "ev_1") else {
            Issue.record("No se borra")
            return
        }
        #expect(saved.keyConflict)
        guard case .unconfirmed = charges.state(eventId: "ev_1") else {
            Issue.record("Se puede revisar")
            return
        }
        #expect(await charges.review(eventId: "ev_1").isRecorded)
        #expect(door.sends.count == 1, "Reenviarlo no dice nada: se pregunta por la llave")
        #expect(door.questions == [KeyMaker.key(7), KeyMaker.key(7)])
    }

    @Test func aFileOfThePreviousVersionWithAConflictIsResolvedByAskingTheKey() async {
        // La versión anterior lo dejaba «No se pudo confirmar» para siempre.
        let store = MemoryPendingChargeStore([Self.unconfirmed(keyConflict: true)])
        let door = ScriptedDoor(lookups: [.success(nil), .success(nil)])
        let charges = charges(store, door)
        await charges.load(eventId: "ev_1")
        guard case .unconfirmed = charges.state(eventId: "ev_1") else {
            Issue.record("Ya se puede revisar")
            return
        }
        guard case .notCharged = await charges.review(eventId: "ev_1") else {
            Issue.record("No cobró")
            return
        }
        #expect(door.sends.isEmpty)
    }

    // MARK: - limited y la lista guardada

    @Test func aLimitedPaymentIsChargedAndNeverWritesTheList() async throws {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(sends: [.success(.payment(.recorded(Self.recorded(limited: true))))])
        let outcome = await charges(store, door).review(eventId: "ev_1")
        guard case .recorded(let recorded) = outcome, recorded.limited else {
            Issue.record("Cobrado, limited: \(outcome)")
            return
        }
        #expect(await listed("r_2") == pendingRegistration, "La lista no se toca")
        #expect(BoxOfficeText.resolved(outcome) == "Cobrado. Tu permiso de Taquilla ya no cubre este registro, así que no se muestran sus boletos. Ya puedes cobrar aquí.")
    }

    @Test func aLimitedSaleIsChargedAndNeverEntersTheList() async throws {
        let store = MemoryPendingChargeStore([Self.unconfirmed(Self.sale)])
        let limited = BoxOfficeSale(
            totalCents: 35000, payment: DoorPayment(id: "pay_2", method: .cash, amountCents: 35000, reference: nil, createdAt: doorNow),
            registration: RosterRegistration(
                id: "r_door", status: .confirmed, sessionId: "se_6", contactName: "", phoneLast4: nil, paymentState: .paid,
                amountDueCents: 0, attendees: [], tickets: [], checkins: [], credentials: []
            ),
            tickets: [], limited: true
        )
        let door = ScriptedDoor(sends: [.success(.sale(.sold(limited)))])
        guard case .sold(let sale) = await charges(store, door).review(eventId: "ev_1"), sale.limited else {
            Issue.record("Vendido, limited")
            return
        }
        #expect(await listed("r_door") == nil, "Un registro sin personas ni boletos no entra a la lista")
    }

    @Test func askingTheKeyWithLimitedIsChargedWithoutDetails() async {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(
            sends: [.failure(AppError(.failed, code: "idempotency_conflict"))],
            lookups: [.success(Self.found(limited: true))]
        )
        let outcome = await charges(store, door).review(eventId: "ev_1")
        guard case .charged(let found) = outcome else {
            Issue.record("Cobró: \(outcome)")
            return
        }
        #expect(found.limited)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(await listed("r_2") == pendingRegistration)
    }

    @Test func askingTheKeyThatChargedAnotherRegistrationIsLeftForThePanel() async {
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(
            sends: [.failure(AppError(.failed, code: "idempotency_conflict"))],
            lookups: [.success(Self.found(registrationId: "r_otro"))]
        )
        let charges = charges(store, door)
        #expect(await charges.review(eventId: "ev_1").isCannotConfirm)
        guard case .cannotConfirm(let charge?) = charges.state(eventId: "ev_1") else {
            Issue.record("Se revisa en el panel")
            return
        }
        #expect(charge.mismatch)
    }

    @Test func askingAKeyThatChargedAndIsNotMineKeepsThePendingToResolveByHand() async {
        // `staffPaymentByKey` contesta `idempotency_conflict`: esa llave cobró en el evento y no es de mi cuenta.
        let store = MemoryPendingChargeStore([Self.unconfirmed()])
        let door = ScriptedDoor(
            sends: [.failure(AppError(.failed, code: "not_found"))],
            lookups: [.failure(AppError(.failed, code: "idempotency_conflict"))]
        )
        let charges = charges(store, door)
        #expect(await charges.review(eventId: "ev_1").isCannotConfirm)
        #expect(sleeps.asked.isEmpty, "No es un `null`: no se espera")
        guard case .cannotConfirm(let charge?) = charges.state(eventId: "ev_1") else {
            Issue.record("Se resuelve a mano")
            return
        }
        #expect(charge.mismatch)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") != .none, "Nunca se borra solo")
    }

    @Test func internalErrorOnTheFirstSendKeepsThePending() async throws {
        // Es lo único que la API puede contestar después de guardar el cobro: aun en el primer envío, no dice nada.
        #expect(ChargeError.classify(AppError(.failed, code: "internal_error")) == .noAnswer)
        for content in [Self.payment, Self.sale] {
            let store = MemoryPendingChargeStore()
            let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: "internal_error"))])
            let charges = charges(store, door)
            #expect(await charges.start(content, eventId: "ev_1").isUnknown)
            #expect(door.questions.isEmpty, "No se pregunta: se revisa con «Revisar»")
            guard case .unconfirmed = charges.state(eventId: "ev_1"), case .charge(let saved) = await store.contents(owner: "cuenta-1", eventId: "ev_1") else {
                Issue.record("Queda sin confirmar, guardado")
                continue
            }
            #expect(saved.attempts == 1)
            #expect(saved.content == content)
        }
    }

    @Test func aChargeOnMyKeyThatIsNotThisOneIsNeverTakenAsMine() async throws {
        let at = doorNow
        func paid(_ cents: Int) -> DoorPayment { DoorPayment(id: "pay_x", method: .cash, amountCents: cents, reference: nil, createdAt: at) }
        let cases: [(String, PendingCharge.Content, DoorCharge)] = [
            ("una venta de otro monto", Self.sale,
             DoorCharge(operation: .sale, registrationId: "r_x", payment: paid(25000), limited: false, sale: nil, recorded: nil)),
            ("un cobro en lugar de la venta", Self.sale,
             DoorCharge(operation: .payment, registrationId: "r_x", payment: paid(35000), limited: false, sale: nil, recorded: nil)),
            ("un cobro de otro monto", Self.payment,
             DoorCharge(operation: .payment, registrationId: "r_2", payment: paid(10000), limited: false, sale: nil, recorded: nil)),
            ("una venta en lugar del cobro", Self.payment,
             DoorCharge(operation: .sale, registrationId: "r_2", payment: paid(25000), limited: false, sale: nil, recorded: nil)),
        ]
        for (what, content, found) in cases {
            let store = MemoryPendingChargeStore([Self.unconfirmed(content)])
            let door = ScriptedDoor(sends: [.failure(AppError(.failed, code: "not_found"))], lookups: [.success(found)])
            let charges = charges(store, door)
            #expect(await charges.review(eventId: "ev_1").isCannotConfirm, "\(what)")
            guard case .cannotConfirm(let kept?) = charges.state(eventId: "ev_1") else {
                Issue.record("\(what): queda para resolverlo a mano")
                continue
            }
            #expect(kept.mismatch, "\(what)")
            #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") != .none, "\(what): nunca se borra solo")
        }
        #expect(await listed("r_2") == pendingRegistration, "La lista no se toca")
    }

    @Test func thePaymentAnswerUpdatesTheSavedListWithItsRegistrationAndTickets() async throws {
        let store = MemoryPendingChargeStore()
        let door = ScriptedDoor(sends: [.success(.payment(.recorded(Self.recorded())))])
        #expect(await charges(store, door).start(Self.payment, eventId: "ev_1").isRecorded)
        let updated = try #require(await listed("r_2"))
        #expect(updated.status == .confirmed)
        #expect(updated.tickets.map(\.status) == [.active], "Con sus boletos activos: ya puede entrar sin bajar la lista")
        #expect(updated.tickets.map(\.id) == ["t_r_2"], "Los boletos que trajo el cobro, no los de antes")
        #expect(updated.totalCents == 25000)
    }

    @Test func aPaymentOfARegistrationNotInTheListDoesNotAddIt() async {
        let store = MemoryPendingChargeStore()
        let other = PendingCharge.Content.payment(
            PaymentRequest(eventId: "ev_1", registrationId: "r_fuera", amountCents: 25000, payment: DoorPaymentInput(method: .cash, reference: nil)),
            names: []
        )
        let recorded = Self.recorded()
        let outside = PaymentRecorded(
            registrationId: "r_fuera", status: .confirmed, totalCents: 25000, amountPaidCents: 25000, balanceDueCents: 0,
            payment: recorded.payment,
            registration: recorded.registration.map {
                RosterRegistration(
                    id: "r_fuera", status: $0.status, sessionId: $0.sessionId, contactName: $0.contactName, phoneLast4: nil,
                    paymentState: $0.paymentState, amountDueCents: 0, attendees: $0.attendees, tickets: $0.tickets, checkins: [], credentials: []
                )
            }
        )
        let door = ScriptedDoor(sends: [.success(.payment(.recorded(outside)))])
        #expect(await charges(store, door).start(other, eventId: "ev_1").isRecorded)
        #expect(await listed("r_fuera") == nil, "Fuera de mi Entrada no entra a la lista por cobrarle")
    }

    // MARK: - Exactamente lo que se mandó

    @Test func theResendSendsExactlyTheInputSavedWhenItWasCharged() async throws {
        // Lo guardó otra versión de la app, que armaba las variables distinto (el celular en null): se manda eso, no lo
        // que armaría esta versión con lo guardado.
        let older = #"{"attendees":[{"name":"Karla Ibarra","phone":null}],"eventId":"ev_1","expectedTotal":35000,"payment":{"method":"cash"},"sessionId":"se_6"}"#
        let charge = PendingCharge(owner: "cuenta-1", eventId: "ev_1", key: KeyMaker.key(7), content: Self.sale, sentInput: older, sentAt: doorNow, attempts: 1)
        let store = MemoryPendingChargeStore([charge])
        let (repository, api) = try RealBoxOfficeTests.repository(answering: ["StaffBoxOfficeSale": "StaffBoxOfficeSale.vendida-9c"])
        guard case .sold = await charges(store, repository).review(eventId: "ev_1") else {
            Issue.record("Vendida")
            return
        }
        let sent = try #require(api.requests.first)
        #expect(sent.variables["input"] == (try JSONDecoder().decode(JSONValue.self, from: Data(older.utf8))))
        #expect(sent.variables["input"] != GraphQLStaffRepository.input(Self.sale), "No lo que armaría esta versión")
        #expect(sent.header("Idempotency-Key") == KeyMaker.key(7).uuidString.lowercased())
    }

    @Test func aNewChargeSavesItsInputBeforeSendingAndTheResendIsIdentical() async throws {
        let store = MemoryPendingChargeStore()
        let (repository, api) = try RealBoxOfficeTests.repository(answering: [:])
        // Sin respuesta que se entienda: queda sin confirmar.
        #expect(await charges(store, repository).start(Self.sale, eventId: "ev_1").isUnknown)
        guard case .charge(let saved) = await store.contents(owner: "cuenta-1", eventId: "ev_1") else {
            Issue.record("Guardado")
            return
        }
        let input = try #require(saved.sentInput)
        #expect((try JSONDecoder().decode(JSONValue.self, from: Data(input.utf8))) == GraphQLStaffRepository.input(Self.sale))
        _ = await charges(store, repository).review(eventId: "ev_1")
        let requests = api.requests.filter { $0.operationName == "StaffBoxOfficeSale" }
        #expect(requests.count == 2)
        #expect(requests[0].variables == requests[1].variables)
    }

    @Test func whatThePreviousVersionSavedWithoutItsInputIsSentBuiltFromWhatWasSaved() async throws {
        let store = MemoryPendingChargeStore([Self.unconfirmed(Self.sale)])
        let (repository, api) = try RealBoxOfficeTests.repository(answering: ["StaffBoxOfficeSale": "StaffBoxOfficeSale.vendida-9c"])
        _ = await charges(store, repository).review(eventId: "ev_1")
        #expect(api.requests.first?.variables["input"] == GraphQLStaffRepository.input(Self.sale))
    }

    @Test func theSavedInputAndTheMismatchSurviveTheFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("charges-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StaffFeature.chargeStore(directory: directory)
        var charge = PendingCharge(
            owner: "cuenta-1", eventId: "ev_1", key: KeyMaker.key(7), content: Self.sale, sentInput: #"{"eventId":"ev_1"}"#,
            sentAt: doorNow, attempts: 2, keyConflict: true
        )
        charge.mismatch = true
        #expect(await store.save(charge))
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .charge(charge))
    }
}
