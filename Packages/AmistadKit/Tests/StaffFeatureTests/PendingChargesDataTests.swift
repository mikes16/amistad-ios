import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Una venta sin confirmar, con todo lo que se manda.
func pendingSale(owner: String = "cuenta-1", eventId: String = "ev_1", key: Int = 1) -> PendingCharge {
    PendingCharge(
        owner: owner, eventId: eventId, key: KeyMaker.key(key),
        content: .sale(
            BoxOfficeRequest(eventId: eventId, sessionId: "se_6", people: [
                WalkIn(name: "Karla Ibarra", phone: "8112345678"),
                WalkIn(name: "Sofía Ibarra", birthDate: CalendarDay(year: 2018, month: 3, day: 9)),
            ]),
            expectedTotalCents: 70000,
            payment: DoorPaymentInput(method: .terminal, reference: "A-123")
        ),
        sentAt: Date(timeIntervalSince1970: 1_797_000_000.456), attempts: 2
    )
}

@Suite("Servidores: el almacén de cobros sin confirmar en archivos")
struct FilePendingChargeStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("charges-\(UUID().uuidString)")

    @Test func savesAndReadsTheSameWithItsOwnerProtectedAndOutOfTheBackup() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = FileLog()
        let store = FilePendingChargeStore(files: log.files(directory: directory))
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(await store.save(pendingSale()))
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .charge(pendingSale()), "Idéntico, con la hora en milisegundos")
        #expect(await store.load(owner: "cuenta-2", eventId: "ev_1") == .none, "Otra cuenta no lo ve")

        let name = "charge-ev_1-6375656e74612d31.json"
        #expect(log.written == [FileLog.Write(name: name, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])])
        #expect(log.written.first?.options == ProtectedFiles.writing)
        #expect(log.excludedFromBackup.contains(name))
        #expect(log.excludedFromBackup.contains(directory.lastPathComponent))

        let payment = PendingCharge(
            owner: "cuenta-1", eventId: "ev_2", key: KeyMaker.key(2),
            content: .payment(
                PaymentRequest(eventId: "ev_2", registrationId: "r_2", amountCents: 10050, payment: DoorPaymentInput(method: .cash, reference: nil)),
                names: ["Laura Méndez"]
            ),
            sentAt: Date(timeIntervalSince1970: 1_797_000_100), lastSentAt: Date(timeIntervalSince1970: 1_797_000_400.25),
            seenAt: Date(timeIntervalSince1970: 1_797_000_900.5), attempts: 3, keyConflict: true
        )
        #expect(await store.save(payment))
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_2") == .charge(payment))
        #expect(await store.remove(owner: "cuenta-1", eventId: "ev_2"))
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_2") == .none)
        #expect(await store.save(pendingSale(eventId: "../fuera")) == false, "Un id que no es un nombre seguro")
    }

    @Test func aFileThatExistsButCannotBeReadNowIsNotNothing() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FilePendingChargeStore(files: ProtectedFiles(directory: directory))
        #expect(await store.save(pendingSale()))
        let file = directory.appendingPathComponent("charge-ev_1-6375656e74612d31.json")
        // Existe y no se puede leer (como antes del primer desbloqueo): no se sabe qué tiene.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .unavailable)
        // Ya se puede: lo que tenga.
        try FileManager.default.removeItem(at: file)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .none)
        #expect(await store.save(pendingSale()))
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .charge(pendingSale()))
    }

    @Test func theEventsOfAnAccountAreListed() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FilePendingChargeStore(files: ProtectedFiles(directory: directory))
        #expect(await store.save(pendingSale(eventId: "ev-2_b")))
        #expect(await store.save(pendingSale(eventId: "ev_1")))
        #expect(await store.save(pendingSale(owner: "cuenta-2", eventId: "ev_3")))
        #expect(await store.eventIds(owner: "cuenta-1") == ["ev-2_b", "ev_1"])
        #expect(await store.eventIds(owner: "cuenta-2") == ["ev_3"])
        #expect(await store.eventIds(owner: "cuenta-3").isEmpty)
    }

    @Test func aWriteThatIsCutLeavesThePreviousOne() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = FailingWrites()
        let store = FilePendingChargeStore(files: ProtectedFiles(directory: directory, write: { data, url, options in
            if failing.on { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: options)
        }))
        #expect(await store.save(pendingSale()))
        failing.on = true
        #expect(await store.save(pendingSale(key: 9)) == false)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .charge(pendingSale()))
    }

    @Test func aFileThatIsNotUnderstoodIsNeitherDeletedNorIgnored() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FilePendingChargeStore(files: ProtectedFiles(directory: directory))
        #expect(await store.save(pendingSale()))
        let file = directory.appendingPathComponent("charge-ev_1-6375656e74612d31.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])

        // De otra versión: puede ser un cobro sin confirmar. Se entrega como tal, sin borrarlo.
        json["version"] = 99
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .unreadable)
        #expect(FileManager.default.fileExists(atPath: file.path))

        // Con otro dueño adentro, con una forma de pago que no se conoce, o cortado: igual.
        json["version"] = 1
        json["owner"] = "cuenta-2"
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .unreadable)
        try Data("{\"version\":1,".utf8).write(to: file)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .unreadable)

        // El que deja un borrado que no pudo quitar el archivo no trae nada.
        try Data("{}".utf8).write(to: file)
        #expect(await store.load(owner: "cuenta-1", eventId: "ev_1") == .none)
    }
}

@MainActor
@Suite("Servidores: los cobros sin confirmar")
struct PendingChargesTests {
    let session = FakeStaffSession()
    let clock = Clock(Date(timeIntervalSince1970: 1_797_000_000))

    func charges(_ store: any PendingChargeStore, repository: GatedBoxOffice = GatedBoxOffice(FakeStaffRepository())) -> PendingCharges {
        let clock = clock
        return PendingCharges(
            store: store, session: session, repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            now: { clock.now }
        )
    }

    @Test func aFileThisVersionCannotReadBlocksTheEventUntilItIsDiscarded() async {
        let store = MemoryPendingChargeStore()
        await store.setUnreadable(owner: "cuenta-1", eventId: "ev_1")
        let charges = charges(store)
        await charges.load(eventId: "ev_1")
        #expect(charges.state(eventId: "ev_1") == .cannotConfirm(nil))
        #expect(await charges.start(.payment(payment, names: []), eventId: "ev_1").isBlocked)
        #expect(await charges.review(eventId: "ev_1").isCannotConfirm)
        #expect(await charges.discard(eventId: "ev_1"))
        #expect(charges.state(eventId: "ev_1") == nil)
        #expect(await store.contents(owner: "cuenta-1", eventId: "ev_1") == .none)
    }

    @Test func noOtherChargeStartsInTheEventWhileOneIsUnconfirmed() async throws {
        let repository = GatedBoxOffice(FakeStaffRepository())
        let store = MemoryPendingChargeStore()
        let charges = charges(store, repository: repository)
        // Con un cobro en camino, otra pantalla del mismo evento no empieza otro.
        let first = Task { await charges.start(.payment(payment, names: ["Laura Méndez"]), eventId: "ev_1") }
        await repository.payments.requested()
        let sale = PendingCharge.Content.sale(
            BoxOfficeRequest(eventId: "ev_1", sessionId: nil, people: [WalkIn(name: "Otra")]), expectedTotalCents: 100,
            payment: DoorPaymentInput(method: .cash, reference: nil)
        )
        #expect(await charges.start(sale, eventId: "ev_1").isBlocked)
        await repository.payments.fail(AppError(.offline))
        #expect(await first.value.isUnknown)
        // Sin respuesta, sigue sin confirmar: otro cobro no sale, ni en el mismo evento con otra pantalla.
        #expect(await charges.start(.payment(payment, names: []), eventId: "ev_1").isBlocked)
        #expect(await repository.log.charges.count == 1)
        // En otro evento sí.
        let other = PaymentRequest(eventId: "ev_2", registrationId: "r_9", amountCents: 100, payment: DoorPaymentInput(method: .cash, reference: nil))
        let elsewhere = Task { await charges.start(.payment(other, names: []), eventId: "ev_2") }
        await repository.payments.requested()
        await repository.payments.answer(recordedOutcome("r_9", total: 100, paid: 100))
        #expect(await elsewhere.value.isRecorded)
    }

    @Test func theWindowIsSixHoursAndNeverMoreThanHalfTheKeyLife() async {
        #expect(PendingCharges.window == 6 * 3600)
        #expect(PendingCharges.window <= 12 * 3600, "Nunca más de la mitad de las 24 h que vive la llave en el servidor")
        let charge = pendingSale()
        let store = MemoryPendingChargeStore([charge])
        let charges = charges(store)
        clock.now = charge.sentAt
        await charges.load(eventId: "ev_1")
        #expect(charges.state(eventId: "ev_1") == .unconfirmed(charge))
        clock.now = charge.sentAt.addingTimeInterval(5 * 3600 + 59 * 60)
        #expect(charges.state(eventId: "ev_1") == .unconfirmed(charge))
        clock.now = charge.sentAt.addingTimeInterval(6 * 3600)
        #expect(charges.state(eventId: "ev_1") == .cannotConfirm(charge))
        // Un reloj muy atrás de cuando salió no dice cuánto pasó: tampoco se arriesga.
        clock.now = charge.sentAt.addingTimeInterval(-3_600)
        #expect(charges.state(eventId: "ev_1") == .cannotConfirm(charge))
    }

    @Test func reopeningWithTheClockBackDoesNotMakeItYounger() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("charges-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = clock.now
        let repository = GatedBoxOffice(FakeStaffRepository())
        let charges = charges(StaffFeature.chargeStore(directory: directory), repository: repository)
        let sending = Task { await charges.start(.payment(payment, names: []), eventId: "ev_1") }
        await repository.payments.requested()
        await repository.payments.fail(AppError(.offline))
        #expect(await sending.value.isUnknown)
        // 6 h 5 min después la app se va al fondo: la hora queda con el cobro.
        clock.now = start.addingTimeInterval(6 * 3600 + 5 * 60)
        await charges.noteTime()
        guard case .charge(let saved) = await StaffFeature.chargeStore(directory: directory).load(owner: "cuenta-1", eventId: "ev_1") else {
            Issue.record("Sigue guardado")
            return
        }
        #expect(saved.seenAt == start.addingTimeInterval(6 * 3600 + 5 * 60))

        // Se reinicia la app con el reloj 7 min atrás (el teléfono dice 5 h 58 min): no rejuvenece.
        clock.now = start.addingTimeInterval(5 * 3600 + 58 * 60)
        let reopened = self.charges(StaffFeature.chargeStore(directory: directory), repository: repository)
        await reopened.load(eventId: "ev_1")
        guard case .cannotConfirm? = reopened.state(eventId: "ev_1") else {
            Issue.record("Ya no se reenvía: \(String(describing: reopened.state(eventId: "ev_1")))")
            return
        }
        #expect(await reopened.review(eventId: "ev_1").isCannotConfirm)
        // Con el reloj 3 h atrás (dice 3 h 5 min), tampoco.
        clock.now = start.addingTimeInterval(3 * 3600 + 5 * 60)
        let again = self.charges(StaffFeature.chargeStore(directory: directory), repository: repository)
        await again.load(eventId: "ev_1")
        guard case .cannotConfirm? = again.state(eventId: "ev_1") else {
            Issue.record("Ya no se reenvía")
            return
        }
        #expect(await repository.log.charges.count == 1, "No volvió a salir")
    }

    @Test func whatCannotBeReadNowBlocksAndIsReadAgain() async {
        let store = MemoryPendingChargeStore()
        await store.setUnavailable(true, owner: "cuenta-1", eventId: "ev_1")
        let repository = GatedBoxOffice(FakeStaffRepository())
        let charges = charges(store, repository: repository)
        await charges.load(eventId: "ev_1")
        #expect(charges.state(eventId: "ev_1") == .unavailable)
        #expect(await charges.start(.payment(payment, names: []), eventId: "ev_1").isBlocked, "No se sabe: no se empieza otro")
        #expect(await charges.review(eventId: "ev_1").isUnavailable)
        #expect(!(await charges.discard(eventId: "ev_1")), "No se descarta lo que no se leyó")
        // Ya se puede leer, y estaba ahí un cobro sin confirmar.
        let charge = pendingSale()
        clock.now = charge.sentAt
        _ = await store.save(charge)
        await store.setUnavailable(false, owner: "cuenta-1", eventId: "ev_1")
        await charges.load(eventId: "ev_1")
        #expect(charges.state(eventId: "ev_1") == .unconfirmed(charge))
        #expect(await repository.log.charges.isEmpty)
    }

    @Test func theUnconfirmedOnesOfMyAccountAreCounted() async {
        let store = MemoryPendingChargeStore([
            pendingSale(eventId: "ev_1"), pendingSale(eventId: "ev_2"), pendingSale(owner: "cuenta-2", eventId: "ev_3"),
        ])
        let charges = charges(store)
        #expect(charges.count == 0)
        await charges.loadAll()
        #expect(charges.count == 2, "Los de mi cuenta, en dos eventos")
        session.switchAccount()
        #expect(charges.count == 0)
        let entry = StaffEntryViewModel(
            repository: FakeStaffRepository(), session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: FakeStaffRepository()),
            unconfirmedCharges: { charges.count }
        )
        session.account = "cuenta-1"
        session.isSignedIn = true
        #expect(entry.unsentNotice == "Tienes cobros en puerta sin confirmar en 2 eventos. No se borra: revísalo en la pantalla del evento cuando vuelvas a entrar con esta cuenta.")
    }

    /// Los eventos a los que lleva «Mi cuenta»: solo los de la cuenta con sesión, aunque ya se hayan leído los de otra.
    @Test func theEventsToVisitAreOnlyThoseOfMyAccount() async {
        let store = MemoryPendingChargeStore([
            pendingSale(eventId: "ev_1"), pendingSale(eventId: "ev_2"), pendingSale(owner: "cuenta-2", eventId: "ev_3"),
        ])
        let charges = charges(store)
        await charges.loadAll()
        #expect(charges.eventIds == ["ev_1", "ev_2"])
        session.switchAccount()
        await charges.loadAll()
        #expect(charges.eventIds == ["ev_3"], "Los de la primera cuenta siguen leídos, pero no son de esta")
        #expect(charges.count == 1)
    }

    @Test func itIsNeverSentWithTheSessionOfAnotherAccount() async {
        let store = SlowChargeStore()
        let repository = GatedBoxOffice(FakeStaffRepository())
        let charges = charges(store, repository: repository)
        let starting = Task { await charges.start(.payment(payment, names: []), eventId: "ev_1") }
        // Se está escribiendo antes de mandarlo cuando entra otra cuenta.
        await store.saves.requested()
        session.switchAccount()
        await store.saves.answer(true)
        #expect(await starting.value.isSessionChanged)
        #expect(await repository.log.charges.isEmpty, "No sale con la sesión de otra cuenta")
    }

    /// Un pago de prueba.
    let payment = PaymentRequest(eventId: "ev_1", registrationId: "r_2", amountCents: 100, payment: DoorPaymentInput(method: .cash, reference: nil))
}

/// Un almacén de cobros cuyo guardado termina cuando la prueba quiere.
actor SlowChargeStore: PendingChargeStore {
    nonisolated let saves = Gate<Bool>()
    private var files: [String: PendingCharge] = [:]

    func load(owner: String, eventId: String) async -> SavedCharge { files["\(owner)|\(eventId)"].map(SavedCharge.charge) ?? .none }
    func eventIds(owner: String) async -> [String] { [] }
    func owners() async -> [String] { [] }
    func save(_ charge: PendingCharge) async -> Bool {
        let saved = (try? await saves.wait()) ?? false
        if saved { files["\(charge.owner)|\(charge.eventId)"] = charge }
        return saved
    }
    func remove(owner: String, eventId: String) async -> Bool {
        files["\(owner)|\(eventId)"] = nil
        return true
    }
}

extension PendingCharges.Outcome {
    var isBlocked: Bool { if case .blocked = self { true } else { false } }
    var isCannotConfirm: Bool { if case .cannotConfirm = self { true } else { false } }
    var isSessionChanged: Bool { if case .sessionChanged = self { true } else { false } }
    var isUnknown: Bool { if case .unknown = self { true } else { false } }
    var isRecorded: Bool { if case .recorded = self { true } else { false } }
    var isUnavailable: Bool { if case .unavailable = self { true } else { false } }
}
