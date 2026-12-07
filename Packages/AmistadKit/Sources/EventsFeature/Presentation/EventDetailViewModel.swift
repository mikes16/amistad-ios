import AmistadCore
import Foundation
import Observation

/// Lo esencial de un evento: cuándo, dónde y de qué se trata.
///
/// Por ahora no pide nada a la API: pinta el evento que se tocó en la lista.
@MainActor
@Observable
public final class EventDetailViewModel {
    public let detail: EventDetail

    public init(event: EventCard) {
        detail = EventDetail(event)
    }
}

/// Los textos de un evento, listos para pintar.
public struct EventDetail: Equatable, Sendable {
    public let imageURL: URL?
    /// La categoría.
    public let overline: String
    public let title: String
    public let isCancelled: Bool
    /// Un renglón por día: la fecha larga y sus horarios.
    public let days: [Line]
    /// El lugar y la sala, o la dirección.
    public let place: Line?
    public let summary: String?
    public let mapsURL: URL?

    public struct Line: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String?
    }

    init(_ event: EventCard) {
        imageURL = webURL(event.imageUrl)
        overline = event.category.name.localized
        title = event.title.localized
        isCancelled = event.status == .cancelled
        days = event.days.map {
            Line(id: $0.id, title: $0.date.date.map(Fmt.longDay) ?? $0.date.iso, subtitle: Fmt.times(of: $0))
        }
        place = event.location.map {
            Line(id: "place", title: $0.name.localized, subtitle: $0.room?.localized ?? $0.address)
        }
        let summary = event.summary?.localized ?? ""
        self.summary = summary.isEmpty ? nil : summary
        mapsURL = webURL(event.location?.mapsUrl)
    }
}
