import AmistadCore
import AmistadTestSupport
import Foundation
import Observation
import Testing
@testable import MessagesFeature

/// Una hora que la prueba mueve.
final class TestClock: @unchecked Sendable {
    var now = Sample.now
}

/// Cuenta los avisos de cambio de un valor observable.
@MainActor
final class Changes {
    var count = 0

    func watch(_ read: @escaping @MainActor @Sendable () -> Void) {
        withObservationTracking {
            read()
        } onChange: {
            Task { @MainActor in
                self.count += 1
                self.watch(read)
            }
        }
    }
}

/// Con sesión, pero sin la llave de la cuenta (la sesión se está soltando).
@MainActor
final class NoKeySession: SessionAccount {
    let isSignedIn = true
    let generation = 1
    var accountKey: String? { nil }
}

@MainActor
@Suite("Mensajes: lo visto en el teléfono")
struct WatchHistoryTests {
    private let session = FixedSession(isSignedIn: false)
    private let clock = TestClock()

    private func history(_ store: MemoryWatchProgressStore = MemoryWatchProgressStore()) -> WatchHistory {
        let clock = clock
        return WatchHistory(store: store, session: session, now: { clock.now })
    }

    private func record(_ model: WatchHistory, _ id: String, _ seconds: Double, duration: Double? = 2520, ended: Bool = false) async {
        await model.record(messageId: id, seconds: seconds, duration: duration, ended: ended, generation: model.generation)
    }

    @Test func barelyStartedDoesNotEnter() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        await record(model, "m_1", 12)
        #expect(await model.continueWatching().isEmpty)
        #expect(await store.saves == 0)

        await record(model, "m_1", 30)
        #expect(await model.continueWatching().map(\.messageId) == ["m_1"])
    }

    @Test func almostCompleteCountsAsWatchedAndStaysWatched() async {
        let model = history()
        await record(model, "m_1", 600)
        await record(model, "m_1", 2400)
        #expect(await model.continueWatching().isEmpty, "Sale de «Seguir viendo»")
        #expect(await model.finishedIds() == ["m_1"])
        #expect(await model.resumePoint(for: "m_1") == nil, "Ya visto: empieza desde el principio")

        // Volver a verlo (también con «Empezar de nuevo») no lo desmarca.
        await record(model, "m_1", 45)
        #expect(await model.finishedIds() == ["m_1"])
        #expect(await model.continueWatching().isEmpty)
    }

    @Test func theBordersOfWatched() {
        // Al 95 %.
        #expect(WatchHistory.isFinished(seconds: 9500, duration: 10000))
        #expect(!WatchHistory.isFinished(seconds: 9400, duration: 10000))
        // A un minuto del final, solo en videos de 10 minutos o más.
        #expect(WatchHistory.isFinished(seconds: 541, duration: 600))
        #expect(!WatchHistory.isFinished(seconds: 539, duration: 600))
        #expect(!WatchHistory.isFinished(seconds: 481, duration: 540), "En algo corto, un minuto sería casi todo")
        #expect(!WatchHistory.isFinished(seconds: 1, duration: 60))
        #expect(!WatchHistory.isFinished(seconds: 60, duration: 120))
        #expect(WatchHistory.isFinished(seconds: 57, duration: 60))
        // Sin duración (o en 0) no se sabe.
        #expect(!WatchHistory.isFinished(seconds: 5000, duration: nil))
        #expect(!WatchHistory.isFinished(seconds: 5000, duration: 0))
    }

    @Test func endingCountsAsWatchedWithoutADuration() async {
        let model = history()
        await record(model, "m_1", 10, duration: nil, ended: true)
        #expect(await model.finishedIds() == ["m_1"])
    }

    @Test func itResumesWhereItWas() async {
        let model = history()
        await record(model, "m_1", 754)
        #expect(await model.resumePoint(for: "m_1") == 754)
        #expect(await model.resumePoint(for: "m_2") == nil)
    }

    @Test func theMostRecentFirstUpToALimit() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        for index in 0 ... WatchHistory.limit {
            clock.now = Sample.now.addingTimeInterval(Double(index))
            await record(model, "m_\(index)", 60, duration: 2000)
        }
        let all = await model.all()
        #expect(all.count == WatchHistory.limit)
        #expect(all.first?.messageId == "m_\(WatchHistory.limit)")
        #expect(!all.contains { $0.messageId == "m_0" }, "Lo más viejo se descarta")
        #expect(await store.entries.count == WatchHistory.limit)

        clock.now = Sample.now.addingTimeInterval(1000)
        await record(model, "m_10", 90, duration: 2000)
        #expect(await model.all().first?.messageId == "m_10")
        #expect(await model.all().filter { $0.messageId == "m_10" }.count == 1)
    }

    @Test func itReadsWhatWasStoredSortedByTime() async {
        let store = MemoryWatchProgressStore(entries: [
            WatchProgress(messageId: "m_old", seconds: 100, duration: 2000, watchedAt: Sample.now.addingTimeInterval(-100), finished: false),
            WatchProgress(messageId: "m_new", seconds: 100, duration: 2000, watchedAt: Sample.now, finished: false),
        ])
        #expect(await history(store).continueWatching().map(\.messageId) == ["m_new", "m_old"])
    }

    @Test func endingASessionClearsButSigningInDoesNot() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        await record(model, "m_1", 100)

        session.isSignedIn = true
        await model.sessionChanged()
        #expect(await model.continueWatching().count == 1, "La misma persona que ya estaba viendo")

        session.isSignedIn = false
        #expect(await model.continueWatching().isEmpty, "Aunque el aviso llegue tarde, la lectura revisa la sesión")
        #expect(await store.clears == 1)

        session.isSignedIn = true
        await record(model, "m_2", 100)
        session.switchAccount()
        await model.sessionChanged()
        #expect(await model.all().isEmpty)
    }

    @Test func whatIsSavedSaysWhoseItIs() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        await record(model, "m_1", 100)
        #expect(await store.saved?.owner == nil, "Sin sesión, de «nadie»")

        session.isSignedIn = true
        await record(model, "m_2", 100)
        #expect(await store.saved?.owner == "cuenta-1", "Con sesión se adopta")
        #expect(await store.entries.map(\.messageId) == ["m_2", "m_1"])
    }

    @Test func whatAnotherAccountSavedIsNotShownAndIsCleared() async {
        // La sesión terminó con la app cerrada: lo guardado es de otra cuenta.
        session.isSignedIn = true
        let other = MemoryWatchProgressStore(entries: [WatchProgress(messageId: "m_1", seconds: 100, duration: 2000, watchedAt: Sample.now, finished: false)], owner: "otra-cuenta")
        #expect(await history(other).all().isEmpty)
        #expect(await other.saved == nil)

        // De una cuenta, y ahora sin sesión: tampoco.
        session.isSignedIn = false
        let account = MemoryWatchProgressStore(entries: [WatchProgress(messageId: "m_1", seconds: 100, duration: 2000, watchedAt: Sample.now, finished: false)], owner: "cuenta-1")
        #expect(await history(account).all().isEmpty)
        #expect(await account.saved == nil)
    }

    @Test func whatNobodySavedIsAdoptedWithASession() async {
        session.isSignedIn = true
        let store = MemoryWatchProgressStore(entries: [WatchProgress(messageId: "m_1", seconds: 100, duration: 2000, watchedAt: Sample.now, finished: false)], owner: nil)
        let model = history(store)
        #expect(await model.continueWatching().map(\.messageId) == ["m_1"])
        #expect(await store.clears == 0)

        // Lo de esta misma cuenta, también.
        let mine = MemoryWatchProgressStore(entries: [WatchProgress(messageId: "m_2", seconds: 100, duration: 2000, watchedAt: Sample.now, finished: false)], owner: "cuenta-1")
        #expect(await history(mine).continueWatching().map(\.messageId) == ["m_2"])
    }

    @Test func aRecordFromASessionThatEndedIsNotSaved() async {
        let store = MemoryWatchProgressStore()
        session.isSignedIn = true
        let model = history(store)
        let opened = model.generation
        session.isSignedIn = false
        await model.record(messageId: "m_1", seconds: 100, duration: 2000, generation: opened)
        #expect(await store.saves == 0)

        // Con otra cuenta en medio, tampoco.
        session.isSignedIn = true
        let other = model.generation
        session.switchAccount()
        await model.record(messageId: "m_1", seconds: 100, duration: 2000, generation: other)
        #expect(await store.saves == 0)

        // Lo abierto después sí guarda.
        await model.record(messageId: "m_1", seconds: 100, duration: 2000, generation: model.generation)
        #expect(await store.saves == 1)
    }

    @Test func signingInIsNotTheEndOfASession() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        let opened = model.generation
        session.isSignedIn = true
        await model.record(messageId: "m_1", seconds: 100, duration: 2000, generation: opened)
        #expect(await store.saved?.owner == "cuenta-1", "Quien estaba viendo sin sesión y entra sigue guardando")
    }

    @Test func signedInWithoutTheAccountKeyNothingIsSavedShownOrCleared() async {
        let mine = SavedWatchProgress(owner: "cuenta-1", entries: [WatchProgress(messageId: "m_1", seconds: 600, duration: 2520, watchedAt: Sample.now, finished: false)])
        let store = MemoryWatchProgressStore(entries: mine.entries, owner: "cuenta-1")
        let session = NoKeySession()
        let model = WatchHistory(store: store, session: session, now: { Sample.now })
        await model.record(messageId: "m_2", seconds: 100, duration: 2000, generation: model.generation)
        #expect(await model.all().isEmpty, "No se sabe de quién es: no se entrega")
        #expect(await store.saves == 0, "Ni se guarda como de «nadie»")
        #expect(await store.clears == 0, "Ni se borra: puede ser de la cuenta de ahora")
        #expect(await store.saved == mine)
    }

    @Test func clearingByHandAndRemovingOneTellObservers() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        let changes = Changes()
        changes.watch { _ = model.version }

        await record(model, "m_1", 100)
        await record(model, "m_2", 100)
        for _ in 0 ..< 20 { await Task.yield() }
        #expect(changes.count == 2, "Cada guardado avisa")

        await model.remove("m_1")
        #expect(await model.all().map(\.messageId) == ["m_2"])
        await model.remove("m_404")
        #expect(await store.saves == 3, "Quitar lo que no está no escribe")

        await model.clear()
        for _ in 0 ..< 20 { await Task.yield() }
        #expect(await model.all().isEmpty)
        #expect(await store.clears == 1)
        #expect(changes.count == 4, "Quitar y «Borrar lo que vi» también avisan")
    }

    @Test func theDefaultsStoreKeepsWhatItSavesWithItsOwner() async throws {
        let defaults = try #require(UserDefaults(suiteName: "watch-\(UUID().uuidString)"))
        let store = MessagesFeature.watchProgressStore(defaults: defaults)
        #expect(await store.load() == nil)
        let entry = WatchProgress(messageId: "m_1", seconds: 754.5, duration: 2520, watchedAt: Sample.now, finished: false)
        await store.save(SavedWatchProgress(owner: "cuenta-1", entries: [entry]))
        #expect(await MessagesFeature.watchProgressStore(defaults: defaults).load() == SavedWatchProgress(owner: "cuenta-1", entries: [entry]))
        await store.save(SavedWatchProgress(owner: nil, entries: [entry]))
        #expect(await store.load()?.owner == nil)

        // El formato viejo (versión 1, sin dueño) o de otra versión no se lee.
        let old = #"{"version": 1, "entries": [{"messageId": "m_1", "seconds": 10, "watchedAt": 0, "finished": false}]}"#
        defaults.set(Data(old.utf8), forKey: DefaultsWatchProgressStore.key)
        #expect(await store.load() == nil)
        let readable = old.replacingOccurrences(of: #""version": 1,"#, with: #""version": 2, "owner": null,"#)
        defaults.set(Data(readable.utf8), forKey: DefaultsWatchProgressStore.key)
        #expect(await store.load()?.entries.map(\.messageId) == ["m_1"], "Lo mismo con versión 2 sí se lee: lo que lo descarta es la versión")

        await store.clear()
        #expect(await store.load() == nil)
    }
}
