import AmistadCore
import Foundation

/// Los eventos que vienen.
public protocol EventsRepository: Sendable {
    /// Una página de eventos desde `day`, del más próximo al más lejano.
    func events(after cursor: String?, from day: CalendarDay) async throws -> Page<EventCard>
}
