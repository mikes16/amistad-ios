import AmistadCore
import Foundation

/// Los eventos sin red, para vistas previas y pruebas.
public actor FakeEventsRepository: EventsRepository {
    private let all: [EventCard]
    private let pageSize: Int
    private let error: AppError?

    /// Lo que se pidió, en orden.
    public private(set) var requests: [(cursor: String?, day: CalendarDay)] = []

    /// - Parameter failing: si es `true`, todo falla sin conexión.
    public init(events: [EventCard] = EventCard.samples, pageSize: Int = 20, failing: Bool = false) {
        all = events
        self.pageSize = pageSize
        error = failing ? AppError(.offline) : nil
    }

    public func events(after cursor: String?, from day: CalendarDay) async throws -> Page<EventCard> {
        requests.append((cursor, day))
        if let error { throw error }
        return Page(slicing: all, first: pageSize, after: cursor)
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
