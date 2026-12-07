import AmistadCore
import AmistadTestSupport
import Foundation
import Testing
@testable import MessagesFeature

/// Una hora que la prueba mueve.
final class TestClock: @unchecked Sendable {
    var now = Sample.now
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

    @Test func barelyStartedDoesNotEnter() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        await model.record(messageId: "m_1", seconds: 12, duration: 2520)
        #expect(await model.continueWatching().isEmpty)
        #expect(await store.saves == 0)

        await model.record(messageId: "m_1", seconds: 30, duration: 2520)
        #expect(await model.continueWatching().map(\.messageId) == ["m_1"])
    }

    @Test func almostCompleteCountsAsWatched() async {
        let model = history()
        await model.record(messageId: "m_1", seconds: 600, duration: 2520)
        await model.record(messageId: "m_1", seconds: 2400, duration: 2520)
        #expect(await model.continueWatching().isEmpty, "Sale de «Seguir viendo»")
        #expect(await model.finishedIds() == ["m_1"])
        #expect(await model.resumePoint(for: "m_1") == nil, "Ya visto: empieza desde el principio")

        // A un minuto del final también, aunque sea menos del 95 %.
        #expect(WatchHistory.isFinished(seconds: 1150, duration: 1200))
        #expect(!WatchHistory.isFinished(seconds: 1000, duration: 1200))
        #expect(!WatchHistory.isFinished(seconds: 5000, duration: nil), "Sin duración no se sabe")
        // Al 95 % de algo largo.
        #expect(WatchHistory.isFinished(seconds: 9500, duration: 10000))
        #expect(!WatchHistory.isFinished(seconds: 9400, duration: 10000))
    }

    @Test func itResumesWhereItWas() async {
        let model = history()
        await model.record(messageId: "m_1", seconds: 754, duration: 2520)
        #expect(await model.resumePoint(for: "m_1") == 754)
        #expect(await model.resumePoint(for: "m_2") == nil)
    }

    @Test func theMostRecentFirstUpToALimit() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        for index in 0 ... WatchHistory.limit {
            clock.now = Sample.now.addingTimeInterval(Double(index))
            await model.record(messageId: "m_\(index)", seconds: 60, duration: 2000)
        }
        let all = await model.all()
        #expect(all.count == WatchHistory.limit)
        #expect(all.first?.messageId == "m_\(WatchHistory.limit)")
        #expect(!all.contains { $0.messageId == "m_0" }, "Lo más viejo se descarta")
        #expect(await store.entries.count == WatchHistory.limit)

        // Volver a ver uno lo pone primero, una sola vez.
        clock.now = Sample.now.addingTimeInterval(1000)
        await model.record(messageId: "m_10", seconds: 90, duration: 2000)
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
        await model.record(messageId: "m_1", seconds: 100, duration: 2000)

        // Entra la misma persona que estaba viendo: se queda.
        session.isSignedIn = true
        await model.sessionChanged()
        #expect(await model.continueWatching().count == 1)

        // Sale: lo de esa sesión se borra, para quien entre después.
        session.isSignedIn = false
        #expect(await model.continueWatching().isEmpty, "Aunque el aviso llegue tarde, la lectura revisa la sesión")
        #expect(await store.clears == 1)

        // Otra cuenta, también.
        session.isSignedIn = true
        await model.record(messageId: "m_2", seconds: 100, duration: 2000)
        session.switchAccount()
        await model.sessionChanged()
        #expect(await model.all().isEmpty)
    }

    @Test func clearingByHandAndRemovingOne() async {
        let store = MemoryWatchProgressStore()
        let model = history(store)
        await model.record(messageId: "m_1", seconds: 100, duration: 2000)
        await model.record(messageId: "m_2", seconds: 100, duration: 2000)
        let version = model.version

        await model.remove("m_1")
        #expect(await model.all().map(\.messageId) == ["m_2"])
        await model.remove("m_404")
        #expect(await store.saves == 3, "Quitar lo que no está no escribe")

        await model.clear()
        #expect(await model.all().isEmpty)
        #expect(await store.clears == 1)
        #expect(model.version > version)
    }

    @Test func theDefaultsStoreKeepsWhatItSaves() async throws {
        let defaults = try #require(UserDefaults(suiteName: "watch-\(UUID().uuidString)"))
        let store = MessagesFeature.watchProgressStore(defaults: defaults)
        #expect(await store.load().isEmpty)
        let entry = WatchProgress(messageId: "m_1", seconds: 754.5, duration: 2520, watchedAt: Sample.now, finished: false)
        await store.save([entry])
        #expect(await MessagesFeature.watchProgressStore(defaults: defaults).load() == [entry], "Otra instancia lee lo mismo")

        defaults.set(Data(#"{"version": 99, "entries": []}"#.utf8), forKey: DefaultsWatchProgressStore.key)
        #expect(await store.load().isEmpty, "De otra versión, nada")
        await store.save([entry])
        await store.clear()
        #expect(await store.load().isEmpty)
    }
}
