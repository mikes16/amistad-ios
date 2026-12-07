import AmistadCore
import Foundation
import Observation

/// El detalle de un evento: cuándo, dónde, de qué se trata y los bloques que pide el evento (agenda,
/// invitados, qué incluye, funciones), en el orden que fijó el panel.
///
/// Si se llega desde una lista, pinta de inmediato lo de la tarjeta y pide el evento completo. La parte de
/// registro no es de Eventos: la pantalla deja un hueco que la app llena con el evento completo (`event`).
/// El evento es público: no depende de la sesión.
@MainActor
@Observable
public final class EventDetailViewModel {
    /// Lo que se pinta: lo de la tarjeta mientras llega el evento completo.
    public private(set) var state: ViewState<EventDetail>
    /// El evento completo, cuando ya llegó.
    public private(set) var event: Event?
    /// No se pudo traer el evento completo y solo se ve lo de la tarjeta: se explica y se ofrece reintentar.
    public private(set) var detailError: AppError?

    private let id: EventCard.ID
    private let repository: any EventsRepository

    /// - Parameter card: el evento como venía en la lista, para pintar algo mientras llega el completo.
    public init(id: EventCard.ID, card: EventCard? = nil, repository: any EventsRepository) {
        self.id = id
        self.repository = repository
        state = card.map { .loaded(EventDetail($0)) } ?? .loading
    }

    public convenience init(event card: EventCard, repository: any EventsRepository) {
        self.init(id: card.id, card: card, repository: repository)
    }

    /// Pide el evento completo. Lo que ya se ve se queda si falla.
    public func load() async {
        state.startLoading()
        do {
            let event = try await repository.event(id: id)
            self.event = event
            detailError = nil
            state = .loaded(EventDetail(event))
        } catch {
            if state.value != nil, event == nil {
                detailError = AppError(error)
            }
            state.fail(with: error)
        }
    }
}

/// Los textos de un evento, listos para pintar.
public struct EventDetail: Equatable, Sendable {
    public let imageURL: URL?
    /// La categoría.
    public let overline: String
    public let title: String
    public let isCancelled: Bool
    /// Un renglón por día: la fecha larga, su horario y su nota.
    public let days: [Line]
    public let place: Place?
    /// La descripción completa o, si no hay, el resumen.
    public let about: String?
    /// Los bloques que pide el evento, en su orden; los vacíos no se muestran. Vacía mientras llega el evento
    /// completo.
    public let blocks: [Block]

    public struct Line: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String?
        public let note: String?
    }

    /// El lugar: el nombre, la sala y la dirección, con el enlace al mapa.
    public struct Place: Equatable, Sendable {
        public let title: String
        public let subtitle: String?
        public let mapsURL: URL?
    }

    /// Una etiqueta de estado.
    public struct Tag: Equatable, Sendable {
        public enum Tone: Sendable {
            case neutral, success, warning
        }

        public let text: String
        public let tone: Tone
    }

    public enum Block: Identifiable, Equatable, Sendable {
        /// La agenda, por día.
        case agenda([AgendaDay])
        case guests([Guest])
        /// «Qué incluye».
        case included([String])
        /// Las funciones, con sus lugares.
        case sessions([Session])

        public var id: String {
            switch self {
            case .agenda: return "agenda"
            case .guests: return "guests"
            case .included: return "included"
            case .sessions: return "sessions"
            }
        }

        /// El título de la sección.
        public var title: String {
            switch self {
            case .agenda: return "Agenda"
            case .guests: return "Invitados"
            case .included: return "Qué incluye"
            case .sessions: return "Funciones"
            }
        }
    }

    public struct AgendaDay: Identifiable, Equatable, Sendable {
        public let id: String
        /// «Sábado 12 de diciembre»; `nil` para lo que no tiene día.
        public let title: String?
        public let items: [AgendaLine]
    }

    public struct AgendaLine: Identifiable, Equatable, Sendable {
        public let id: String
        /// «6:00 p.m.»; `nil` mientras no se define.
        public let time: String?
        public let title: String
        /// Quién habla y la sala.
        public let detail: String?
    }

    public struct Guest: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let from: String?
        public let photoURL: URL?
    }

    public struct Session: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let subtitle: String
        public let availability: Tag
    }

    /// Lo de la tarjeta, mientras llega el evento completo.
    init(_ card: EventCard) {
        self.init(card: card, description: nil, blocks: [])
    }

    init(_ event: Event) {
        self.init(card: event.card, description: event.description, blocks: Self.blocks(of: event))
    }

    private init(card: EventCard, description: LocalizedText?, blocks: [Block]) {
        imageURL = webURL(card.imageUrl)
        overline = card.category.name.localized
        title = card.title.localized
        isCancelled = card.status == .cancelled
        days = card.days.map {
            Line(
                id: $0.id,
                title: $0.date.date.map(Fmt.longDay) ?? $0.date.iso,
                subtitle: Fmt.hours(of: $0),
                note: $0.note.map(\.localized).flatMap { $0.isEmpty ? nil : $0 }
            )
        }
        place = card.location.map {
            let detail = [$0.room?.localized, $0.address].compactMap { $0 }.filter { !$0.isEmpty }
            return Place(
                title: $0.name.localized,
                subtitle: detail.isEmpty ? nil : detail.joined(separator: " · "),
                mapsURL: webURL($0.mapsUrl)
            )
        }
        let about = description?.localized ?? card.summary?.localized ?? ""
        self.about = about.isEmpty ? nil : about
        self.blocks = blocks
    }

    private static func blocks(of event: Event) -> [Block] {
        var seen: Set<EventBlock> = []
        return event.rules.display.blocks.compactMap { kind -> Block? in
            guard seen.insert(kind).inserted else { return nil }
            switch kind {
            case .agenda:
                let days = agenda(of: event)
                return days.isEmpty ? nil : .agenda(days)
            case .guests:
                let guests = event.guests.sorted { $0.sort < $1.sort }.map {
                    Guest(id: $0.id, name: $0.name, from: $0.from, photoURL: webURL($0.photoUrl))
                }
                return guests.isEmpty ? nil : .guests(guests)
            case .included:
                let lines = event.rules.display.included.map(\.localized).filter { !$0.isEmpty }
                return lines.isEmpty ? nil : .included(lines)
            case .sessions:
                let sessions = event.sessions.sorted { $0.startsAt < $1.startsAt }.map(session)
                return sessions.isEmpty ? nil : .sessions(sessions)
            case .unknown:
                return nil
            }
        }
    }

    /// La agenda por día, en el orden de los días del evento; lo que no tiene día va al final.
    private static func agenda(of event: Event) -> [AgendaDay] {
        let items = event.agenda.sorted {
            switch ($0.startsAt, $1.startsAt) {
            case let (lhs?, rhs?) where lhs != rhs: return lhs < rhs
            default: return $0.sort < $1.sort
            }
        }
        let line = { (item: AgendaItem) -> AgendaLine in
            let detail = [item.speaker, item.room?.localized].compactMap { $0 }.filter { !$0.isEmpty }
            return AgendaLine(
                id: item.id,
                time: item.startsAt.map(Fmt.time),
                title: item.title.localized,
                detail: detail.isEmpty ? nil : detail.joined(separator: " · ")
            )
        }
        let dayIds = Set(event.card.days.map(\.id))
        var days = event.card.days.compactMap { day -> AgendaDay? in
            let lines = items.filter { $0.dayId == day.id }.map(line)
            return lines.isEmpty ? nil : AgendaDay(id: day.id, title: day.date.date.map(Fmt.longDay), items: lines)
        }
        let loose = items.filter { $0.dayId.map { !dayIds.contains($0) } ?? true }.map(line)
        if !loose.isEmpty {
            days.append(AgendaDay(id: "loose", title: nil, items: loose))
        }
        return days
    }

    private static func session(_ session: EventSession) -> Session {
        let room = session.room?.localized
        let title: String
        var details: [String]
        if let named = session.title?.localized, !named.isEmpty {
            title = named
            details = [Fmt.dayAndTime(session.startsAt)]
        } else {
            title = Fmt.time(session.startsAt)
            details = [Fmt.longDay(session.startsAt)]
        }
        if let room, !room.isEmpty { details.append(room) }
        return Session(
            id: session.id,
            title: title,
            subtitle: details.joined(separator: " · "),
            availability: tag(for: session.availability)
        )
    }

    private static func tag(for availability: Availability) -> Tag {
        switch availability {
        case .open: return Tag(text: "Disponible", tone: .success)
        case .few(let count): return Tag(text: Fmt.placesLeft(count), tone: .warning)
        case .full: return Tag(text: "Lleno", tone: .warning)
        case .cancelled: return Tag(text: "Cancelada", tone: .neutral)
        }
    }
}
