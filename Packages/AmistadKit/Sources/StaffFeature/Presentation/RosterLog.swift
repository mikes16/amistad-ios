import AmistadCore
import Foundation
import Observation

/// Los cambios a las listas guardadas (`RosterChanges`), observables: la pantalla de la lista y la del evento leen
/// `version(of:)` en su `reloadKey` y vuelven a leer la lista cuando otra la actualizó o la borró.
@MainActor
@Observable
public final class RosterLog: RosterChanges {
    private var versions: [String: Int] = [:]

    public init() {}

    public func version(of eventId: String) -> Int {
        versions[eventId] ?? 0
    }

    public func record(_ eventId: String) {
        versions[eventId, default: 0] += 1
    }
}

public extension OfflineRosters {
    /// Con su propio `RosterLog`.
    convenience init(
        store: any RosterStore,
        session: any SessionAccount,
        repository: any RosterRepository,
        pageSize: Int = 100,
        now: @escaping @Sendable () -> Date = { Date() },
        elapsed: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.init(
            store: store, session: session, repository: repository, changes: RosterLog(), pageSize: pageSize, now: now, elapsed: elapsed
        )
    }
}
