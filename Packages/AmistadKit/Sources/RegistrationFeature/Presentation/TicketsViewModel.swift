import AmistadCore
import Foundation
import Observation

/// Mis boletos, por evento: todos, o los de un registro. Abren sin señal.
///
/// Con red, la API manda: lo que llega se muestra y se guarda en el teléfono (`OfflineTickets`), y un boleto
/// anulado deja de estar. Si la API no contesta, se muestra lo guardado con esta sesión, solo de eventos que no
/// han terminado, con «Guardados el …» a la vista. Lo de otra sesión no se muestra.
@MainActor
@Observable
public final class TicketsViewModel {
    /// Qué boletos se ven.
    public enum Scope: Hashable, Sendable {
        /// Todos los míos.
        case all
        /// Los de un registro.
        case registration(MyRegistration.ID)
    }

    /// «Mis boletos», «Boletos».
    public let navigationTitle: String

    /// Lo que se ve, de qué sesión es y si es lo guardado.
    private var loaded: (state: ViewState<[TicketGroup]>, savedNote: String?, generation: Int)?
    private let scope: Scope
    private let repository: any TicketsRepository
    private let offline: OfflineTickets
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let now: @Sendable () -> Date

    /// - Parameter now: la hora de ahora; las pruebas la fijan.
    public init(
        scope: Scope,
        repository: any TicketsRepository,
        offline: OfflineTickets,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.scope = scope
        self.repository = repository
        self.offline = offline
        self.session = session
        self.changes = changes
        self.now = now
        switch scope {
        case .all: navigationTitle = "Mis boletos"
        case .registration: navigationTitle = "Boletos"
        }
    }

    /// Cambia al entrar o salir y cada vez que cambian mis registros (también al guardar un pase compartido).
    public var reloadKey: [Int] { [session.generation, changes.version] }

    /// Los boletos por evento. Sin sesión, pide entrar; lo de otra sesión no se ve.
    public var state: ViewState<[TicketGroup]> {
        guard session.isSignedIn else { return .failed(AppError(.unauthenticated)) }
        guard let loaded, loaded.generation == session.generation else { return .loading }
        return loaded.state
    }

    /// «Sin conexión. Son los boletos guardados el sábado 12 de diciembre, 9:12 a.m.» si lo que se ve es lo
    /// guardado en el teléfono; `nil` con lo de la API.
    public var savedNote: String? {
        guard session.isSignedIn, let loaded, loaded.generation == session.generation else { return nil }
        return loaded.savedNote
    }

    public func load() async {
        guard session.isSignedIn else {
            loaded = nil
            return
        }
        let generation = session.generation
        let version = changes.version
        let previous = loaded.flatMap { $0.generation == generation ? $0 : nil }
        var state = previous?.state ?? .loading
        state.startLoading()
        loaded = (state, previous?.savedNote, generation)
        do {
            // Los de un registro también si su evento ya terminó (para verlos); la lista, solo los que sirven.
            let tickets = try await repository.tickets(includePast: scope != .all)
            let date = now()
            // De otra sesión, o pedida antes de un cambio: ya viene lo nuevo. Ni se muestra ni se guarda.
            guard session.generation == generation, changes.version == version else { return }
            loaded = (Self.loadedState(of: shown(tickets, now: date), now: date), nil, generation)
            // Para abrirlos sin señal (`OfflineTickets` vuelve a revisar la sesión).
            await offline.save(tickets, at: date, generation: generation)
        } catch {
            // Cancelada: no es «Sin conexión» ni cuenta como hecha; queda lo que se veía y al volver se pide de nuevo.
            if isCancellation(error) {
                if session.generation == generation { loaded = (previous?.state ?? .loading, previous?.savedNote, generation) }
                return
            }
            let failure = AppError(error)
            let saved = await offline.saved()
            // Lo mismo con un error: si ya viene una carga más nueva, no dice «Sin conexión».
            guard session.generation == generation, changes.version == version else { return }
            if let saved {
                let date = now()
                loaded = (Self.loadedState(of: shown(saved.tickets, now: date), now: date), Self.savedNote(saved.savedAt, failure: failure), generation)
            } else {
                state.fail(with: failure)
                loaded = (state, nil, generation)
            }
        }
    }

    // MARK: - Privado

    /// Los del alcance y activos. En «Mis boletos», de eventos que no han terminado; los de un registro, también
    /// si ya terminó (se marcan).
    private func shown(_ tickets: [Ticket], now: Date) -> [Ticket] {
        tickets.filter { ticket in
            guard ticket.status == .active else { return false }
            switch scope {
            case .all: return !ticket.eventEnded(now: now)
            case .registration(let id): return ticket.registrationId == id
            }
        }
    }

    private static func loadedState(of tickets: [Ticket], now: Date) -> ViewState<[TicketGroup]> {
        let groups = TicketGroup.groups(tickets, now: now)
        return groups.isEmpty ? .empty : .loaded(groups)
    }

    static func savedNote(_ savedAt: Date, failure: AppError) -> String {
        let when = Fmt.dayAndTimeInSentence(savedAt)
        return failure.reason == .offline
            ? Fmt.sentence("Sin conexión. Son los boletos guardados el \(when)")
            : Fmt.sentence("No pudimos actualizar tus boletos. Son los guardados el \(when)")
    }
}

/// Los boletos de un evento.
public struct TicketGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// «Sábado 12 de diciembre».
    public let date: String?
    public let tickets: [TicketRow]

    /// Por evento, en el orden en que empiezan; dentro de cada uno, por hora de la función.
    static func groups(_ tickets: [Ticket], now: Date) -> [TicketGroup] {
        let byEvent = Dictionary(grouping: tickets, by: \.event.id)
        let events = byEvent.values.compactMap(\.first).map(\.event)
            .sorted { ($0.startsOn, $0.id) < ($1.startsOn, $1.id) }
        return events.map { event in
            let tickets = (byEvent[event.id] ?? []).sorted {
                ($0.sessionStartsAt ?? .distantPast, $0.id) < ($1.sessionStartsAt ?? .distantPast, $1.id)
            }
            return TicketGroup(
                id: event.id,
                title: event.title.localized,
                date: Fmt.eventDays(event),
                tickets: tickets.map { TicketRow($0, now: now) }
            )
        }
    }
}

/// Un boleto en la lista.
public struct TicketRow: Identifiable, Equatable, Sendable {
    public let ticket: Ticket
    /// «Boleto» o «Pase de Ana López».
    public let title: String
    /// «Función del viernes 18 de diciembre, 6:00 p.m. · Daniel, Ana y Mateo».
    public let detail: String?

    public var id: Ticket.ID { ticket.id }

    init(_ ticket: Ticket, now: Date) {
        self.ticket = ticket
        let names = ticket.holders.map(\.name)
        switch ticket.kind {
        case .pass:
            title = names.first.map { "Pase de \($0)" } ?? "Pase"
        case .ticket, .unknown:
            title = "Boleto"
        }
        var parts: [String] = []
        if ticket.eventEnded(now: now) {
            parts.append("El evento ya terminó")
        }
        if let startsAt = ticket.sessionStartsAt {
            parts.append(Fmt.session(startsAt))
        }
        if ticket.kind != .pass, !names.isEmpty {
            parts.append(Fmt.names(names))
        }
        if ticket.shared {
            parts.append("Compartido contigo")
        }
        detail = parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
