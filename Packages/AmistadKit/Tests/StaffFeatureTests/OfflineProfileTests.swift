import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import StaffFeature

/// Mis permisos de prueba con todo: un permiso que vence, una solicitud decidida y una llave.
private let full = profile([
    staffEvent(grants: [grant(.checkin, id: "g1", sessionId: "se_1"), grant(.boxOffice, id: "g2", expiresAt: december12.addingTimeInterval(3_600.123_4))]),
    staffEvent("ev_2", grants: [grant(.totals, id: "g3", dayId: "d_1")], startsOn: CalendarDay(year: 2027, month: 1, day: 22), endsOn: CalendarDay(year: 2027, month: 1, day: 24)),
], requests: [
    StaffAccessRequest(
        id: "rq", eventId: "ev_1", eventTitle: LocalizedText(es: "Obra", en: "Play"), permission: .checkin, status: .rejected,
        createdAt: december12.addingTimeInterval(0.000_7), decidedAt: december12.addingTimeInterval(60)
    ),
])

@MainActor
@Suite("Servidores: mis permisos guardados")
struct OfflineProfileTests {
    private let session = FakeStaffSession()
    private let store = MemoryProfileStore()

    @Test func savesAndDeliversToTheSameAccount() async {
        let model = OfflineProfile(store: store, session: session)
        await model.save(full, at: december12)
        let saved = await model.saved()
        #expect(saved?.profile == full)
        #expect(saved?.owner == "cuenta-1")
        #expect(saved?.savedAt == december12)
        #expect(saved?.profile.ticketKeys.count == 1, "Las llaves de los boletos van con mis permisos")
    }

    @Test func anotherAccountsProfileIsNotDeliveredAndIsRemoved() async {
        await _ = store.save(StoredStaffProfile(owner: "otra-cuenta", profile: full, savedAt: december12))
        let model = OfflineProfile(store: store, session: session)
        #expect(await model.saved() == nil)
        #expect(await store.contents == nil)
    }

    @Test func endingTheSessionAndLaunchingWithoutOneRemoveIt() async {
        let model = OfflineProfile(store: store, session: session)
        await model.save(full, at: december12)
        session.isSignedIn = false
        await model.sessionChanged()
        #expect(await store.contents == nil)

        session.isSignedIn = true
        await model.save(full, at: december12)
        session.isSignedIn = false
        let launched = OfflineProfile(store: store, session: session)
        await launched.launched(protectedDataAvailable: false)
        #expect(await store.contents != nil, "Antes del primer desbloqueo no se toca")
        await launched.launched(protectedDataAvailable: true)
        #expect(await store.contents == nil)
    }

    @Test func aProfileWhoseRemovalFailedIsNotDeliveredAndIsRetried() async {
        let model = OfflineProfile(store: store, session: session)
        await model.save(full, at: december12)
        await store.setFailures(remove: true)
        session.isSignedIn = false
        await model.sessionChanged()
        // Entra la misma cuenta: lo de la sesión que terminó no se entrega.
        session.isSignedIn = true
        await model.sessionChanged()
        #expect(await model.saved() == nil)
        await store.setFailures(remove: false)
        #expect(await model.saved() == nil)
        #expect(await store.contents == nil, "Se volvió a intentar")
        // Uno nuevo de esta sesión sí se entrega.
        await model.save(full, at: december12)
        #expect(await model.saved()?.profile == full)
    }

    @Test func whatArrivesWithAnotherSessionIsNotDelivered() async {
        await _ = store.save(StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: december12))
        let model = OfflineProfile(store: store, session: session)
        session.switchAccount()
        #expect(await model.saved() == nil, "Es de la cuenta de antes")
    }
}

@Suite("Servidores: el archivo de mis permisos")
struct FileProfileStoreTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID().uuidString)")
    private var file: URL { directory.appendingPathComponent("profile.json") }

    @Test func whatIsReadIsExactlyWhatWasSaved() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StaffFeature.profileStore(directory: directory)
        let saved = StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: Date())
        #expect(await store.save(saved))
        #expect(await store.load() == saved)
    }

    @Test func itIsWrittenAtOnceProtectedAndOutOfBackups() async {
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = FileLog()
        let store = FileProfileStore(files: log.files(directory: directory))
        #expect(await store.save(StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: december12)))
        #expect(log.written == [.init(name: "profile.json", options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])])
        #expect(log.excludedFromBackup == [directory.lastPathComponent, "profile.json"])
    }

    @Test func anotherVersionWithoutOwnerOrCutIsNotDeliveredAndIsRemoved() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileProfileStore(files: ProtectedFiles(directory: directory))
        #expect(await store.save(StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: december12)))
        let data = try Data(contentsOf: file)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["version"] = 99
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        #expect(await store.load() == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        #expect(await store.save(StoredStaffProfile(owner: "", profile: full, savedAt: december12)))
        #expect(await store.load() == nil, "Sin dueño")

        #expect(await store.save(StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: december12)))
        let whole = try Data(contentsOf: file)
        try whole.prefix(whole.count / 2).write(to: file)
        #expect(await store.load() == nil, "Cortado")
    }

    @Test func aRemovalThatCannotBeDoneIsMarkedAndNotDelivered() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        struct Denied: Error {}
        let store = FileProfileStore(files: ProtectedFiles(directory: directory, remove: { _ in throw Denied() }))
        #expect(await store.save(StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: december12)))
        // Ni quitar ni escribir encima: en lugar del archivo hay una carpeta con algo dentro.
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file.appendingPathComponent("algo"))
        #expect(await store.remove() == false)

        try FileManager.default.removeItem(at: file)
        try JSONEncoder().encode(StoredProfileDTO(StoredStaffProfile(owner: "cuenta-1", profile: full, savedAt: december12))).write(to: file)
        let restarted = FileProfileStore(files: ProtectedFiles(directory: directory))
        #expect(await restarted.load() == nil, "Marcado: no se entrega, tampoco después de reiniciar")
        #expect(!FileManager.default.fileExists(atPath: file.path), "Y se quita")
    }
}
