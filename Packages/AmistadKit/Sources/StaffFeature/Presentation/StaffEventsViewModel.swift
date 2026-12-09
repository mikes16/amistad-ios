import AmistadCore
import Foundation
import Observation

/// «Eventos»: todos los eventos donde tengo permisos (`staffMe.events`), para abrir uno de otro día y bajar su lista
/// con anticipación. Los que no han terminado primero, por fecha; los que ya terminaron, al final. Viene de lo que la
/// entrada ya pidió: jalar para refrescar vuelve a pedir mis permisos.
@MainActor
@Observable
public final class StaffEventsViewModel {
    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        /// «Sábado 12 de diciembre».
        public let dates: String
        /// «Entrada · Taquilla».
        public let permissions: String
        public let hasEnded: Bool
        /// La iglesia canceló el evento (`staffMe.events[].cancelled`): se dice, y no se opera.
        public let isCancelled: Bool
    }

    private let profile: @MainActor () -> StaffProfile?
    private let refreshProfile: @MainActor () async -> Void
    private let now: @Sendable () -> Date

    public init(
        profile: @escaping @MainActor () -> StaffProfile?,
        refresh: @escaping @MainActor () async -> Void = {},
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.profile = profile
        refreshProfile = refresh
        self.now = now
    }

    public var rows: [Row] {
        let date = now()
        let today = CalendarDay(date)
        let events = (profile()?.events ?? []).filter { !$0.permissions(at: date).isEmpty }
        let upcoming = events.filter { $0.endsOn >= today }.sorted { ($0.startsOn, $0.id) < ($1.startsOn, $1.id) }
        let past = events.filter { $0.endsOn < today }.sorted { ($0.startsOn, $0.id) > ($1.startsOn, $1.id) }
        return (upcoming + past).map { event in
            Row(
                id: event.id,
                title: event.title.localized,
                dates: StaffText.dates(event.startsOn, event.endsOn),
                permissions: event.permissions(at: date).map(\.title).joined(separator: " · "),
                hasEnded: event.endsOn < today,
                isCancelled: event.cancelled
            )
        }
    }

    /// Jalar para refrescar: vuelve a pedir mis permisos.
    public func refresh() async {
        await refreshProfile()
    }
}
