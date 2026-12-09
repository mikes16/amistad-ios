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

/// Los cambios a los cobros sin confirmar (`ChargeChanges`), observables: la taquilla y el cobro de un registro abiertos
/// a la vez (en dos pestañas) se ponen al día cuando uno de ellos lo resuelve.
@MainActor
@Observable
public final class ChargeLog: ChargeChanges {
    public private(set) var version = 0

    public init() {}

    public func record() {
        version += 1
    }
}

public extension PendingCharges {
    /// Con su propio `ChargeLog`.
    convenience init(
        store: any PendingChargeStore,
        session: any SessionAccount,
        repository: any BoxOfficeRepository,
        rosters: OfflineRosters,
        now: @escaping @MainActor () -> Date = { Date() },
        makeKey: @escaping () -> UUID = { UUID() },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.init(
            store: store, session: session, repository: repository, rosters: rosters, changes: ChargeLog(), now: now, makeKey: makeKey,
            sleep: sleep
        )
    }
}
