import AmistadCore
import Foundation
import Observation

/// Los cambios a las entradas guardadas (`ScanChanges`), observables: el contador de pendientes, el historial del
/// turno y los avisos se vuelven a dibujar con cada entrada marcada y cada respuesta de la API.
@MainActor
@Observable
public final class ScanLog: ScanChanges {
    public private(set) var version = 0

    public init() {}

    public func record() {
        version += 1
    }
}

public extension ScanQueue {
    /// Con su propio `ScanLog`.
    convenience init(
        store: any ScanStore,
        session: any SessionAccount,
        repository: any CheckinRepository,
        rosters: OfflineRosters?,
        deviceId: String?,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(store: store, session: session, repository: repository, rosters: rosters, changes: ScanLog(), deviceId: deviceId, now: now)
    }
}
