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
    private let card: EventCard?
    private let repository: any EventsRepository
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - card: el evento como venía en la lista, para pintar algo mientras llega el completo.
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        id: EventCard.ID,
        card: EventCard? = nil,
        repository: any EventsRepository,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.id = id
        self.card = card
        self.repository = repository
        self.now = now
        state = card.map { .loaded(EventDetail($0)) } ?? .loading
    }

    public convenience init(event card: EventCard, repository: any EventsRepository) {
        self.init(id: card.id, card: card, repository: repository)
    }

    /// «Agendar»: lo que se agrega al calendario. Con funciones, una por cada función que todavía no empieza (la
    /// pantalla pregunta cuál si hay varias); sin funciones, el evento de su primer a su último día, en hora de
    /// Saltillo. Vacía si el evento se canceló o ya pasó: no se ofrece. Tampoco mientras no llega el evento
    /// completo (o si falló): sin él no se sabe si tiene funciones, y se agendaría por días en vez de preguntar.
    public var calendarEntries: [CalendarEntry] {
        guard let event, event.card.status != .cancelled else { return [] }
        let card = event.card
        let now = now()
        let place = CalendarEntry.place(of: card)
        if !event.sessions.isEmpty {
            return event.upcomingSessions(now: now).map { session in
                let name = session.title?.localized.nonEmpty
                let room = session.room?.localized.nonEmpty
                return CalendarEntry(
                    id: session.id,
                    title: [card.title.localized, name].compactMap { $0 }.joined(separator: " · "),
                    choice: [name, Fmt.dayAndTime(session.startsAt)].compactMap { $0 }.joined(separator: " · "),
                    location: [place, room].compactMap { $0 }.joined(separator: " · ").nonEmpty,
                    start: session.startsAt,
                    end: session.endsAt.flatMap { $0 > session.startsAt ? $0 : nil }
                        ?? session.startsAt.addingTimeInterval(CalendarEntry.defaultLength)
                )
            }
        }
        guard let entry = CalendarEntry(days: card, place: place), entry.end > now else { return [] }
        return [entry]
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

/// Un evento para agregar al calendario («Agendar»), ya con sus horas o sus días.
public struct CalendarEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// Cómo se nombra al elegir entre varias funciones: «Función de la tarde · Sábado 12 de diciembre, 6:00 p.m.».
    public let choice: String
    public let location: String?
    /// Con horas: cuándo empieza. De días completos: la medianoche del primer día en Saltillo (para ordenar).
    public let start: Date
    /// Con horas: cuándo termina. De días completos: la medianoche en Saltillo después del último día (cuándo ya
    /// pasó). No es lo que va al calendario: eso lo da `eventDates(in:)`.
    public let end: Date
    /// De días completos: del primero al último, sin hora.
    public let days: ClosedRange<CalendarDay>?

    /// Sin hora: de un día a otro, completos.
    public var isAllDay: Bool { days != nil }

    /// Lo que dura algo que no dice cuándo termina.
    static let defaultLength: TimeInterval = 2 * 60 * 60

    /// Con horas.
    init(id: String, title: String, choice: String, location: String?, start: Date, end: Date) {
        self.id = id
        self.title = title
        self.choice = choice
        self.location = location
        self.start = start
        self.end = end
        days = nil
    }

    /// El evento sin funciones, por sus días (ordenados). Con horas solo si todos los días las traen: del primero a
    /// la hora en que empieza al último a la hora en que termina (en hora de la iglesia; sin hora de fin, dos horas
    /// después de su último inicio). Si a alguno le falta la hora, días completos del primero al último: así un
    /// evento de varios días nunca se agenda como unas horas.
    init?(days card: EventCard, place: String?) {
        let days = card.days.sorted { $0.date < $1.date }
        let first = days.first?.date ?? card.startsOn
        let last = days.last?.date ?? card.endsOn
        title = card.title.localized
        choice = card.title.localized
        location = place
        id = card.id
        if let firstDay = days.first, let lastDay = days.last, days.allSatisfy({ $0.startTime != nil }),
           let start = Self.date(first, clock: firstDay.startTime),
           let lastStart = Self.date(last, clock: lastDay.secondStartTime ?? lastDay.startTime) {
            self.start = start
            if let end = Self.date(last, clock: lastDay.endTime), end > start {
                self.end = end
            } else {
                self.end = max(lastStart, start).addingTimeInterval(Self.defaultLength)
            }
            self.days = nil
        } else {
            guard first <= last, let start = Self.date(first, clock: "00:00"), let lastMidnight = Self.date(last, clock: "00:00"),
                  let end = ChurchTime.calendar.date(byAdding: .day, value: 1, to: lastMidnight) else { return nil }
            self.start = start
            self.end = end
            self.days = first ... last
        }
    }

    /// Las fechas que van a la hoja del calendario.
    ///
    /// - Con horas: los instantes, en la zona de Saltillo.
    /// - De días completos: sin zona (un evento «flotante»: EventKit pide armar sus fechas con el calendario del
    ///   teléfono, documentación de `EKCalendarItem.timeZone`), y el fin es el último día, no la medianoche
    ///   siguiente: el fin de un evento de días completos incluye su día, y con la medianoche siguiente quedaría un
    ///   día de más.
    ///
    /// Los días se arman con el calendario gregoriano en la zona del teléfono, no con `Calendar.current`: con otro
    /// calendario del teléfono (budista, japonés) el año 2026 se leería como otro.
    ///
    /// - Parameter timeZone: la del teléfono; las pruebas usan otra.
    public func eventDates(timeZone: TimeZone = .current) -> (start: Date, end: Date, timeZone: TimeZone?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let days,
              let start = calendar.date(from: DateComponents(year: days.lowerBound.year, month: days.lowerBound.month, day: days.lowerBound.day)),
              let end = calendar.date(from: DateComponents(year: days.upperBound.year, month: days.upperBound.month, day: days.upperBound.day))
        else { return (start, end, ChurchTime.timeZone) }
        return (start, end, nil)
    }

    /// Un día a una hora `HH:MM`, en la hora de la iglesia.
    static func date(_ day: CalendarDay, clock: String?) -> Date? {
        guard let clock else { return nil }
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return ChurchTime.calendar.date(from: DateComponents(
            year: day.year, month: day.month, day: day.day, hour: parts[0], minute: parts[1]
        ))
    }

    /// «Iglesia · Román Cepeda 139»: el lugar y la dirección.
    static func place(of card: EventCard) -> String? {
        guard let location = card.location else { return nil }
        return [location.name.localized.nonEmpty, location.address?.nonEmpty].compactMap { $0 }.joined(separator: " · ").nonEmpty
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
