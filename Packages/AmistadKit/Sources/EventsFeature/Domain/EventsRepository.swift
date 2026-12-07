import AmistadCore
import Foundation

/// Los eventos que vienen y el detalle de cada uno.
public protocol EventsRepository: Sendable {
    /// Una página de eventos desde `day`, del más próximo al más lejano.
    func events(after cursor: String?, from day: CalendarDay) async throws -> Page<EventCard>
    /// Un evento completo: días, funciones, agenda, invitados y reglas.
    func event(id: EventCard.ID) async throws -> Event
}
