@testable import AmistadAPI
import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

@Suite("Servidores: subir entradas a la API")
struct SubmitCheckinsTests {
    @Test func theResultsOfABatch() throws {
        let full = try GraphQLClient.decode(StaffSubmitCheckinsResponse.self, from: sample("StaffSubmitCheckins.full"), status: 200).toDomain()
        #expect(full.serverTime != nil, "La hora del servidor, para saber qué tan atrasado va el teléfono")
        let outcome = try #require(full.outcomes.first)
        #expect(outcome.sessionId != nil, "Dónde quedó la entrada, como lo decidió la API")
        #expect(outcome.dayId != nil)
        #expect(outcome.attendeeId != nil)
        #expect(outcome.checkinId != nil)
        #expect(outcome.firstScannedAt != nil)
        #expect(outcome.firstScannedBy != nil)
        #expect(outcome.replacedLaterScan)
        #expect(outcome.scannedAtAdjusted)

        let minimal = try GraphQLClient.decode(StaffSubmitCheckinsResponse.self, from: sample("StaffSubmitCheckins.minimal"), status: 200).toDomain()
        #expect(minimal.outcomes.first?.attendeeId == nil)
        #expect(minimal.outcomes.first?.checkinId == nil)
        #expect(minimal.outcomes.first?.firstScannedAt == nil)
        #expect(minimal.outcomes.first?.sessionId == nil)
    }

    @Test func theClientIdIsKeptInLowercaseAsThePhoneMakesIt() throws {
        // `UUID().uuidString` es en mayúsculas; el teléfono manda y guarda en minúsculas. Una respuesta que lo
        // devolviera de otra forma igual se reconoce.
        let body = Data(#"{"data":{"staffSubmitCheckins":{"results":[{"clientId":"5E5B0C3A-1111-4222-8333-944455556666","attendeeId":"a1","result":"accepted","checkinId":"c1","message":"Entrada registrada.","firstScannedAt":null,"firstScannedBy":null,"replacedLaterScan":false,"scannedAtAdjusted":false}],"serverTime":"2026-12-12T18:00:00.000Z"}}}"#.utf8)
        let outcome = try #require(try GraphQLClient.decode(StaffSubmitCheckinsResponse.self, from: body, status: 200).toDomain().outcomes.first)
        #expect(outcome.clientId == "5e5b0c3a-1111-4222-8333-944455556666")
    }

    @Test func everyResultTheAPIKnowsAndOneItDoesNot() {
        for value in ["accepted", "duplicate", "reentry", "wrong_session", "payment_pending", "void", "unknown", "out_of_scope", "invalid"] {
            #expect(CheckinOutcome.Result(apiValue: value).rawValue == value)
        }
        #expect(CheckinOutcome.Result(apiValue: "algo_nuevo") == .other)
    }

    @Test func aBatchGoesWithItsKeyAGenerousTimeoutAndExactlyTheChosenPeople() async throws {
        let api = RecordingAPI(responding: try sample("StaffSubmitCheckins.full"))
        let repository = StaffFeature.liveRepository(api: api.client)
        let key = UUID(uuidString: "5E5B0C3A-1111-4222-8333-944455556666")!
        var byHand = doorScan(2, people: ["a2", "a3"], at: Date(timeIntervalSince1970: 1_797_000_000.123), offline: false)
        byHand = DoorScan(
            id: byHand.id, eventId: "ev_1", ticketCode: nil, people: byHand.people, scannedAt: byHand.scannedAt, point: nil,
            sessionId: "se_6", offline: false, registrationId: "r_2", contactName: "",
            target: CheckinTarget(sessionId: nil, dayId: "d_12"),
            scannedBy: ""
        )
        _ = try await repository.submitCheckins(
            eventId: "ev_1", deviceId: "telefono-1", scans: [doorScan(1, at: Date(timeIntervalSince1970: 1_797_000_000)), byHand],
            idempotencyKey: key
        )
        let request = try #require(api.requests.first)
        #expect(request.operationName == "StaffSubmitCheckins")
        #expect(request.query == (try Operations.staffSubmitCheckins.document()))
        #expect(request.header("Idempotency-Key") == "5e5b0c3a-1111-4222-8333-944455556666")
        #expect(request.timeout == 120)
        // Sin `dayId`, aunque la entrada cuente en un día: la API lo saca de la hora (y si la corrige, de la suya).
        #expect(request.variables == ["input": .object([
            "eventId": .string("ev_1"),
            "deviceId": .string("telefono-1"),
            "checkins": .array([
                .object([
                    "clientId": .string("scan-1"),
                    "ticketCode": .string(Vectors.dev),
                    "attendeeIds": .array([.string("a1")]),
                    "scannedAt": .string("2026-12-11T14:40:00.000Z"),
                    "point": .string("Puerta 1"),
                    "offline": .bool(true),
                ]),
                .object([
                    "clientId": .string("scan-2"),
                    "attendeeIds": .array([.string("a2"), .string("a3")]),
                    "scannedAt": .string("2026-12-11T14:40:00.123Z"),
                    "sessionId": .string("se_6"),
                    "offline": .bool(false),
                ]),
            ]),
        ])])
    }

    @Test func theSameBatchIsSentExactlyTheSame() async throws {
        let api = RecordingAPI(responding: try sample("StaffSubmitCheckins.full"))
        let repository = StaffFeature.liveRepository(api: api.client)
        let key = UUID()
        let scans = (1 ... 3).map { doorScan($0) }
        _ = try await repository.submitCheckins(eventId: "ev_1", deviceId: nil, scans: scans, idempotencyKey: key)
        _ = try await repository.submitCheckins(eventId: "ev_1", deviceId: nil, scans: scans, idempotencyKey: key)
        let requests = api.requests
        #expect(requests[0].variables == requests[1].variables)
        #expect(requests[0].header("Idempotency-Key") == requests[1].header("Idempotency-Key"))
        guard case .object(let input)? = requests[0].variables["input"] else {
            Issue.record("Sin input")
            return
        }
        #expect(input["deviceId"] == nil, "Sin teléfono, no se manda")
    }

    @Test func whatTheAPIDoesNotAcceptSaysWhy() async throws {
        let body = Data("""
        {"errors":[{"message":"Datos inválidos","extensions":{"code":"validation_failed","fields":[{"field":"input.checkins.0.scannedAt","message":"Fecha inválida."}]}}]}
        """.utf8)
        let api = RecordingAPI(responding: body)
        do {
            _ = try await StaffFeature.liveRepository(api: api.client).submitCheckins(eventId: "ev_1", deviceId: nil, scans: [doorScan(1)], idempotencyKey: UUID())
            Issue.record("Debía fallar")
        } catch {
            #expect(error as? StaffRejected == StaffRejected(message: "Fecha inválida.", fields: ["input.checkins.0.scannedAt": "Fecha inválida."]))
        }
    }

    @Test func theCryptoOfTheDataLayerIsTheOneOfTheAPIModule() {
        let crypto = StaffFeature.ticketCrypto
        #expect(Base64URL.encode(crypto.sha256(Data(Vectors.real.utf8))) == Vectors.realHash)
        #expect(TicketVerifier(keys: [Vectors.devKey], crypto: crypto).check(Vectors.real) != .forged)
    }
}

@Suite("Servidores: el almacén de entradas en archivos")
struct FileScanStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scans-\(UUID().uuidString)")

    private func stored(owner: String = "cuenta-1", eventId: String = "ev_1") -> StoredScans {
        var answered = doorScan(2, people: ["a2", "a3"], at: Date(timeIntervalSince1970: 1_797_000_000.456))
        answered = answered.answered(.answered([
            CheckinOutcome(clientId: "scan-2", attendeeId: "a2", result: .accepted, checkinId: "ci_1", message: "Entrada registrada.",
                           firstScannedAt: nil, firstScannedBy: nil, replacedLaterScan: true, scannedAtAdjusted: false),
            CheckinOutcome(clientId: "scan-2", attendeeId: "a3", result: .duplicate, checkinId: "ci_2", message: "Ya entró.",
                           firstScannedAt: Date(timeIntervalSince1970: 1_796_999_000.789), firstScannedBy: "Laura", replacedLaterScan: false, scannedAtAdjusted: true),
        ]), at: Date(timeIntervalSince1970: 1_797_000_100.5))
        let held = doorScan(3).answered(.held(.permission, "Sin permiso."), at: Date(timeIntervalSince1970: 1_797_000_200))
        let rejected = doorScan(4).answered(.held(.rejected, "Id inválido."), at: Date(timeIntervalSince1970: 1_797_000_300))
        var rules = doorRules(.perDay, reentry: true, credentials: [.badge, .wristband])
        rules = DoorRules(
            eventId: eventId, startsOn: rules.startsOn, endsOn: rules.endsOn, checkinMode: rules.checkinMode,
            reentryAllowed: rules.reentryAllowed, credentials: rules.credentials, points: rules.points, days: rules.days,
            sessions: rules.sessions + [StaffSession(id: "se_t", title: LocalizedText(es: "Matutina", en: "Morning"), startsAt: doorNow, endsAt: doorNow.addingTimeInterval(3_600), dayId: nil, cancelled: false)]
        )
        return StoredScans(
            owner: owner, eventId: eventId, rules: rules,
            shift: ScanShift(point: "Puerta 1", sessionId: "se_6", day: CalendarDay(year: 2026, month: 12, day: 12)),
            scans: [doorScan(1, eventId: eventId), answered, held, rejected], batch: PendingBatch(key: KeyMaker.key(7), scanIds: ["scan-1"])
        )
    }

    @Test func savesAndReadsTheSameWithItsOwnerProtectedAndOutOfTheBackup() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = FileLog()
        let store = FileScanStore(files: log.files(directory: directory))
        let key = ScanFileKey(owner: "cuenta-1", eventId: "ev_1")
        #expect(await store.load(key) == nil)
        #expect(await store.save(stored()))
        #expect(await store.load(key) == stored(), "Idéntico, con las fechas en milisegundos")
        #expect(await store.load(ScanFileKey(owner: "cuenta-2", eventId: "ev_1")) == nil)

        let name = "scans-ev_1-6375656e74612d31.json"
        #expect(log.written == [FileLog.Write(name: name, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])])
        #expect(log.written.first?.options == ProtectedFiles.writing)
        #expect(log.excludedFromBackup.contains(name))
        #expect(log.excludedFromBackup.contains(directory.lastPathComponent))
    }

    @Test func eachAccountAndEventHasItsFile() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileScanStore(files: ProtectedFiles(directory: directory))
        #expect(await store.save(stored()))
        #expect(await store.save(stored(owner: "cuenta-2")))
        #expect(await store.save(stored(eventId: "ev-2_b")))
        #expect(await store.keys() == [
            ScanFileKey(owner: "cuenta-1", eventId: "ev-2_b"),
            ScanFileKey(owner: "cuenta-1", eventId: "ev_1"),
            ScanFileKey(owner: "cuenta-2", eventId: "ev_1"),
        ])
        #expect(await store.load(ScanFileKey(owner: "cuenta-2", eventId: "ev_1"))?.owner == "cuenta-2")
        #expect(await store.remove(ScanFileKey(owner: "cuenta-2", eventId: "ev_1")))
        #expect(await store.keys().count == 2)
        #expect(await store.save(stored(eventId: "../fuera")) == false, "Un id que no es un nombre seguro")
    }

    @Test func aWriteThatIsCutLeavesThePreviousOne() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = FailingWrites()
        let store = FileScanStore(files: ProtectedFiles(directory: directory, write: { data, url, options in
            if failing.on { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: options)
        }))
        #expect(await store.save(stored()))
        failing.on = true
        var changed = stored()
        changed.scans.append(doorScan(9))
        #expect(await store.save(changed) == false)
        #expect(await store.load(ScanFileKey(owner: "cuenta-1", eventId: "ev_1")) == stored())
    }

    @Test func aFileThatIsNotUnderstoodIsSetAsideNotDeletedCountedAndReadAgainLater() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileScanStore(files: ProtectedFiles(directory: directory))
        let key = ScanFileKey(owner: "cuenta-1", eventId: "ev_1")
        #expect(await store.save(stored()))
        let file = directory.appendingPathComponent("scans-ev_1-6375656e74612d31.json")
        let original = try Data(contentsOf: file)
        // Otra versión del formato (una app más nueva, y luego una vieja).
        var json = try #require(try JSONSerialization.jsonObject(with: original) as? [String: Any])
        json["version"] = 99
        let newer = try JSONSerialization.data(withJSONObject: json)
        try newer.write(to: file)
        #expect(await store.load(key) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let aside = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".unreadable") }
        #expect(aside.count == 1)
        #expect(try Data(contentsOf: directory.appendingPathComponent(aside[0])) == newer, "Puede traer entradas sin subir: no se borra")
        #expect(await store.keys().isEmpty, "Apartado: ya no se lee")
        // Se cuenta, para avisar: las que no tienen respuesta (la pendiente y las dos retenidas).
        #expect(await store.setAside() == [SetAsideScans(key: key, entries: 3)])

        // Lo siguiente empieza uno nuevo; otro que tampoco se entiende se aparta sin pisar al primero.
        #expect(await store.save(stored()))
        try Data("no es json".utf8).write(to: file)
        #expect(await store.load(key) == nil)
        #expect(await store.setAside().map(\.entries).sorted() == [1, 3], "Uno que no se entiende nada cuenta como una")

        // Una versión que sí lo entiende lo vuelve a su lugar al arrancar (si el lugar está libre).
        try original.write(to: directory.appendingPathComponent(aside[0]))
        await store.retrySetAside()
        #expect(await store.load(key) == stored())
        #expect(await store.setAside().count == 1, "El que no se entiende sigue apartado")

        // El que deja un borrado que no pudo quitar el archivo no trae nada.
        try Data("{}".utf8).write(to: file)
        #expect(await store.load(key) == nil)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aFileSetAsideThatIsUnderstoodLaterJoinsTheOneThatTookItsPlace() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileScanStore(files: ProtectedFiles(directory: directory))
        let key = ScanFileKey(owner: "cuenta-1", eventId: "ev_1")
        #expect(await store.save(stored()))
        let file = directory.appendingPathComponent("scans-ev_1-6375656e74612d31.json")
        let original = try Data(contentsOf: file)
        // Esta versión no lo entiende: se aparta…
        try Data("no es json".utf8).write(to: file)
        #expect(await store.load(key) == nil)
        // …y se sigue escaneando: su lugar lo ocupa uno nuevo (con una entrada que también está en el apartado).
        let newer = StoredScans(owner: "cuenta-1", eventId: "ev_1", scans: [doorScan(1), doorScan(5)])
        #expect(await store.save(newer))
        // Una versión que lo entiende (aquí: se arregla el apartado) los junta en cuanto lee ese archivo (la cola lo lee
        // una vez y lo tiene en memoria: nunca sin lo apartado), sin repetir ninguna entrada.
        let aside = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first { $0.hasSuffix(".unreadable") })
        try original.write(to: directory.appendingPathComponent(aside))
        let merged = try #require(await store.load(key))
        #expect(merged.scans.map(\.id) == ["scan-2", "scan-3", "scan-4", "scan-1", "scan-5"])
        #expect(merged.scans.filter(\.isUnsent).count == 4, "La pendiente, las dos retenidas y la nueva")
        #expect(merged.rules == stored().rules)
        #expect(merged.shift == stored().shift)
        #expect(merged.batch == nil, "Su lote llevaba una entrada que ya está en el nuevo: se arma otro")
        #expect(await store.setAside().isEmpty, "Ya no está apartado")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".unreadable") }.isEmpty)
        #expect(await store.load(key) == merged, "Quedó escrito")
    }

    @Test func aFileThatIsStillNotUnderstoodLeavesOnlyByHandAndOnlyThatAccounts() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileScanStore(files: ProtectedFiles(directory: directory))
        for (owner, hex) in [("cuenta-1", "6375656e74612d31"), ("cuenta-2", "6375656e74612d32")] {
            #expect(await store.save(stored(owner: owner)))
            try Data("no es json".utf8).write(to: directory.appendingPathComponent("scans-ev_1-\(hex).json"))
            #expect(await store.load(ScanFileKey(owner: owner, eventId: "ev_1")) == nil)
        }
        await store.retrySetAside()
        #expect(await store.setAside().count == 2, "Sigue sin entenderse: se queda")
        #expect(await store.discardSetAside(owner: "cuenta-1") == 1)
        #expect(await store.setAside().map(\.key?.owner) == ["cuenta-2"], "Lo de otra cuenta no se toca")
    }

    @Test func discardingFirstJoinsWhatIsAlreadyUnderstood() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileScanStore(files: ProtectedFiles(directory: directory))
        let key = ScanFileKey(owner: "cuenta-1", eventId: "ev_1")
        #expect(await store.save(stored()))
        let file = directory.appendingPathComponent("scans-ev_1-6375656e74612d31.json")
        let original = try Data(contentsOf: file)
        try Data("no es json".utf8).write(to: file)
        #expect(await store.load(key) == nil)
        // Una versión que lo entiende, antes de leer ese archivo, y además otro apartado que no se entiende.
        let readable = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first { $0.hasSuffix(".unreadable") })
        try original.write(to: directory.appendingPathComponent(readable))
        #expect(await store.save(stored(eventId: "ev_2")))
        try Data("tampoco".utf8).write(to: directory.appendingPathComponent("scans-ev_2-6375656e74612d31.json"))
        #expect(await store.load(ScanFileKey(owner: "cuenta-1", eventId: "ev_2")) == nil)

        // «Descartar lo que no se pudo leer»: el que ya se entiende se junta, solo el otro se borra.
        #expect(await store.discardSetAside(owner: "cuenta-1") == 1)
        #expect(await store.setAside().isEmpty)
        #expect(await store.load(key)?.scans.map(\.id) == stored().scans.map(\.id), "Sus entradas no se perdieron")
    }

    @Test func aFileWhoseOwnerInsideIsNotTheOneOfItsNameIsNotDelivered() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileScanStore(files: ProtectedFiles(directory: directory))
        #expect(await store.save(stored(owner: "cuenta-1")))
        // El archivo de la cuenta 1 aparece con el nombre de la cuenta 2.
        let mine = directory.appendingPathComponent("scans-ev_1-6375656e74612d31.json")
        let theirs = directory.appendingPathComponent("scans-ev_1-6375656e74612d32.json")
        try FileManager.default.moveItem(at: mine, to: theirs)
        #expect(await store.load(ScanFileKey(owner: "cuenta-2", eventId: "ev_1")) == nil)
        #expect(await store.setAside().count == 1, "No se borra: se aparta")
    }
}

final class FailingWrites: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var on: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
