import AmistadCore
import Foundation

/// Los eventos sin red, para vistas previas y pruebas.
public actor FakeEventsRepository: EventsRepository {
    private let all: [EventCard]
    private let details: [EventCard.ID: Event]
    private let pageSize: Int
    private var error: (any Error)?

    /// Lo que se pidió, en orden.
    public private(set) var requests: [(cursor: String?, day: CalendarDay)] = []
    /// Los eventos que se pidieron completos, en orden.
    public private(set) var detailRequests: [EventCard.ID] = []

    /// - Parameters:
    ///   - details: los eventos completos que se pueden pedir; otro id no existe (`not_found`).
    ///   - failing: si es `true`, todo falla sin conexión.
    public init(
        events: [EventCard] = EventCard.samples,
        details: [Event] = [.retreat, .play],
        pageSize: Int = 20,
        failing: Bool = false
    ) {
        all = events
        self.details = Dictionary(details.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    /// Desde ahora todo falla con esto (`nil`: ya no falla).
    public func setFailure(_ error: (any Error)?) {
        self.error = error
    }

    public func events(after cursor: String?, from day: CalendarDay) async throws -> Page<EventCard> {
        requests.append((cursor, day))
        if let error { throw error }
        return Page(slicing: all, first: pageSize, after: cursor)
    }

    public func event(id: EventCard.ID) async throws -> Event {
        detailRequests.append(id)
        if let error { throw error }
        guard let event = details[id] else { throw AppError(.failed, code: "not_found") }
        return event
    }
}

public extension EventsViewModel {
    static func preview(_ scenario: PreviewScenario = .samples) -> EventsViewModel {
        let repository = FakeEventsRepository(
            events: scenario == .empty ? [] : EventCard.samples,
            failing: scenario == .offline
        )
        return EventsViewModel(repository: repository, now: { Sample.now })
    }
}

public extension EventDetailViewModel {
    /// El detalle de un evento de ejemplo: con los ejemplos, el congreso; sin conexión, solo lo de su tarjeta.
    static func preview(_ event: Event = .retreat, scenario: PreviewScenario = .samples) -> EventDetailViewModel {
        EventDetailViewModel(
            event: event.card,
            repository: FakeEventsRepository(details: [event], failing: scenario == .offline)
        )
    }
}
