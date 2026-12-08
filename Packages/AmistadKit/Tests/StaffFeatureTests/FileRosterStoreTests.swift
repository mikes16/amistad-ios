import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

@Suite("Servidores: el almacén de listas en archivos")
struct FileRosterStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rosters-\(UUID().uuidString)")

    private func roster(_ eventId: String = "ev_1", owner: String = "cuenta-1") -> StoredRoster {
        StoredRoster(
            eventId: eventId, owner: owner, scope: "session:se_1",
            registrations: [registration("r_1", "José Treviño", phone: "4567"), registration("r_2", status: .pendingPayment, payment: .pending, due: 25_000)],
            since: Date(timeIntervalSince1970: 1_000.123), syncedAt: Date(timeIntervalSince1970: 2_000),
            ticketKeys: [TicketKey(keyId: "k1", algorithm: "Ed25519", publicKey: "AAAA", pem: "PEM", isCurrent: true)]
        )
    }

    private func file(_ eventId: String = "ev_1") -> URL {
        directory.appendingPathComponent("roster-\(eventId).json")
    }

    @Test func savesAndReadsTheSameWithItsOwner() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileRosterStore(directory: directory)
        #expect(await store.load(eventId: "ev_1") == nil)
        #expect(await store.save(roster()))
        #expect(await store.save(roster("ev_2", owner: "cuenta-2")))
        #expect(await store.load(eventId: "ev_1") == roster())
        #expect(await store.load(eventId: "ev_2")?.owner == "cuenta-2")
        #expect(await store.eventIds() == ["ev_1", "ev_2"])

        #expect(await store.remove(eventId: "ev_1"))
        #expect(await store.load(eventId: "ev_1") == nil)
        #expect(await store.eventIds() == ["ev_2"])
        #expect(await store.remove(eventId: "ev_9"), "Lo que no existe ya está borrado")
    }

    @Test func anOldFormatOrACutFileIsNotDeliveredAndIsRemoved() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileRosterStore(directory: directory)
        #expect(await store.save(roster()))

        // Otra versión del formato.
        let data = try Data(contentsOf: file())
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["version"] = 99
        try JSONSerialization.data(withJSONObject: json).write(to: file())
        #expect(await store.load(eventId: "ev_1") == nil)
        #expect(!FileManager.default.fileExists(atPath: file().path))

        // Una escritura que se cortó a la mitad (sin `.atomic`, como un archivo copiado a medias).
        #expect(await store.save(roster()))
        let full = try Data(contentsOf: file())
        try full.prefix(full.count / 2).write(to: file())
        #expect(await store.load(eventId: "ev_1") == nil)
        #expect(!FileManager.default.fileExists(atPath: file().path))

        // Sin dueño.
        try Data(#"{"version":2,"eventId":"ev_1","owner":"","scope":"event","since":0,"syncedAt":0,"ticketKeys":[],"registrations":[]}"#.utf8).write(to: file())
        #expect(await store.load(eventId: "ev_1") == nil)

        // De otro evento (el archivo cambió de nombre).
        #expect(await store.save(roster("ev_2")))
        try FileManager.default.moveItem(at: file("ev_2"), to: file("ev_3"))
        #expect(await store.load(eventId: "ev_3") == nil)
    }

    @Test func aWriteThatFailsKeepsTheListBefore() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let good = FileRosterStore(directory: directory)
        #expect(await good.save(roster()))
        struct NoSpace: Error {}
        let full = FileRosterStore(directory: directory, writeData: { _, _, _ in throw NoSpace() })
        var changed = roster()
        changed = changed.applying([registration("r_3")], since: changed.since, syncedAt: changed.syncedAt, ticketKeys: [])
        #expect(await full.save(changed) == false)
        #expect(await good.load(eventId: "ev_1") == roster(), "La anterior se queda, entera")
    }

    @Test func eachFileIsWrittenAtOnceProtectedAndOutOfBackups() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = FileLog()
        let store = FileRosterStore(files: log.files(directory: directory))
        #expect(await store.save(roster()))
        #expect(log.written == [.init(name: "roster-ev_1.json", options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])])
        #expect(log.excludedFromBackup == [directory.lastPathComponent, "roster-ev_1.json"], "La carpeta y el archivo")
    }

    @Test func whatIsReadIsExactlyWhatWasSaved() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileRosterStore(directory: directory)
        // La hora del teléfono, con más precisión que milisegundos: se guarda en milisegundos y vuelve idéntica.
        for offset in [0.000_123_4, 0.000_5, 0.999_9, 0.123_456_7] {
            let saved = StoredRoster(
                eventId: "ev_1", owner: "cuenta-1", scope: "event", registrations: [registration("r_1")],
                since: Date(timeIntervalSince1970: 1_797_000_000 + offset), syncedAt: Date().addingTimeInterval(offset), ticketKeys: []
            )
            #expect(await store.save(saved))
            let read = await store.load(eventId: "ev_1")
            #expect(read == saved)
            #expect(read?.syncedAt.timeIntervalSinceReferenceDate == saved.syncedAt.timeIntervalSinceReferenceDate)
        }
    }

    @Test func aRemovalThatCannotBeDoneIsMarkedAndNeverDeliveredAgain() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        // Quitar falla, y escribir encima también (en lugar del archivo hay una carpeta con algo dentro).
        struct Denied: Error {}
        let denied = FileRosterStore(directory: directory, removeItem: { _ in throw Denied() })
        #expect(await denied.save(roster()))
        try FileManager.default.removeItem(at: file())
        try FileManager.default.createDirectory(at: file(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file().appendingPathComponent("algo"))
        #expect(await denied.remove(eventId: "ev_1") == false)
        #expect(await denied.eventIds() == ["ev_1"], "Sigue en la lista para reintentar")
        #expect(await denied.retryRemovals() == false)

        // Al reiniciar la app (otro almacén sobre la misma carpeta) sigue marcado: no se entrega.
        try FileManager.default.removeItem(at: file())
        try JSONEncoder().encode(StoredRosterDTO(roster())).write(to: file())
        let restarted = FileRosterStore(directory: directory)
        #expect(await restarted.load(eventId: "ev_1") == nil, "Una lista cuyo borrado falló no se entrega")
        #expect(await restarted.retryRemovals())
        #expect(!FileManager.default.fileExists(atPath: file().path))
        #expect(await restarted.eventIds() == [])
        // Guardar de nuevo la quita de las marcadas: lo de antes ya no está.
        #expect(await restarted.save(roster()))
        #expect(await restarted.load(eventId: "ev_1") == roster())
    }

    @Test func aRemovalThatFailsLeavesAFileNobodyReads() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        struct Denied: Error {}
        let store = FileRosterStore(directory: directory, removeItem: { _ in throw Denied() })
        #expect(await store.save(roster()))
        #expect(await store.remove(eventId: "ev_1"), "Se escribe encima uno vacío y sin dueño")
        #expect(await store.load(eventId: "ev_1") == nil)
    }

    @Test func anEventIdThatIsNotAFileNameIsNotUsed() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileRosterStore(directory: directory)
        // Con una carpeta `roster-x`, «x/../../fuera» saldría de la carpeta de las listas.
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("roster-x"), withIntermediateDirectories: true)
        let outside = "fuera-\(UUID().uuidString)"
        let escaped = directory.deletingLastPathComponent().appendingPathComponent("\(outside).json")
        defer { try? FileManager.default.removeItem(at: escaped) }
        #expect(await store.save(roster("x/../../\(outside)")) == false)
        #expect(!FileManager.default.fileExists(atPath: escaped.path))
        #expect(await store.load(eventId: "x/../../\(outside)") == nil)
        #expect(await store.save(roster("ev 1")) == false, "Solo letras, números, - y _ (los ids de la API son UUID)")
        #expect(await store.eventIds() == [])
    }
}
