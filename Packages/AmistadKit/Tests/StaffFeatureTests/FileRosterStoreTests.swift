import AmistadCore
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
        try Data(#"{"version":1,"eventId":"ev_1","owner":"","scope":"event","since":0,"syncedAt":0,"ticketKeys":[],"registrations":[]}"#.utf8).write(to: file())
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
        let full = FileRosterStore(directory: directory, writeData: { _, _ in throw NoSpace() })
        var changed = roster()
        changed = changed.applying([registration("r_3")], since: changed.since, syncedAt: changed.syncedAt, ticketKeys: [])
        #expect(await full.save(changed) == false)
        #expect(await good.load(eventId: "ev_1") == roster(), "La anterior se queda, entera")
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
