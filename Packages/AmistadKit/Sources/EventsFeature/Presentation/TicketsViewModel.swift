import AmistadCore
import Foundation
import Observation

/// Los boletos de un registro, cada uno con su código QR para la entrada.
@MainActor
@Observable
public final class TicketsViewModel {
    /// «Boleto» o «Boletos».
    public let navigationTitle: String
    public let eventTitle: String
    /// La fecha larga del evento.
    public let date: String?
    /// Los boletos activos, o vacía si el registro todavía no tiene.
    public let state: ViewState<[TicketCard]>

    public init(registration: MyRegistration) {
        let tickets = registration.activeTickets
        navigationTitle = tickets.count == 1 ? "Boleto" : "Boletos"
        eventTitle = registration.event.title.localized
        date = registration.event.startsOn.date.map(Fmt.longDay)
        let cards = tickets.enumerated().map { index, ticket in
            TicketCard(ticket, index: index, total: tickets.count)
        }
        state = cards.isEmpty ? .empty : .loaded(cards)
    }
}

/// Un boleto con lo que se pinta junto a su QR.
public struct TicketCard: Identifiable, Equatable, Sendable {
    public let id: String
    /// «Boleto», «Pase 2 de 3».
    public let label: String
    /// El código firmado que va en el QR.
    public let code: String
    /// La hora de su sesión, si tiene.
    public let time: String?

    init(_ ticket: TicketSummary, index: Int, total: Int) {
        id = ticket.id
        let name = ticket.kind == .pass ? "Pase" : "Boleto"
        label = total > 1 ? "\(name) \(index + 1) de \(total)" : name
        code = ticket.code
        time = ticket.sessionStartsAt.map(Fmt.time)
    }
}
