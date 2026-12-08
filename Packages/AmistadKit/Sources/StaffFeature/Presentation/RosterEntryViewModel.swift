import AmistadCore
import Foundation
import Observation

/// Un registro de la lista: a nombre de quién, su estado, el pago, cada persona (activa o no) con su pase, las entradas
/// ya marcadas y lo que se le entregó, y los boletos del registro. Si le falta pagar y tengo Taquilla que lo alcanza
/// (con red), se le puede cobrar («Cobrar $250»). Se vuelve a leer de la lista guardada cuando cambia (al cobrarle).
@MainActor
@Observable
public final class RosterEntryViewModel {
    /// Una persona del registro, como se muestra.
    public struct Person: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let isActive: Bool
        /// «Pase activo», «Pase anulado»; `nil` si el evento da un boleto por registro.
        public let pass: String?
        /// «Entró el sábado 12 de diciembre, 6:05 p.m. · Puerta 1 · Daniel Ramírez».
        public let checkins: [String]
        /// «Gafete entregado».
        public let credentials: [String]
    }

    public private(set) var registration: RosterRegistration
    private let sessions: [StaffSession]
    private let canCollect: @MainActor () -> Bool
    private let latest: @MainActor () async -> RosterRegistration?

    /// - Parameters:
    ///   - sessions: las funciones del evento, para nombrar la del registro.
    ///   - canCollect: tengo Taquilla que alcanza este registro y hay red.
    ///   - latest: el registro como está ahora en la lista guardada, si sigue ahí.
    public init(
        registration: RosterRegistration,
        sessions: [StaffSession] = [],
        canCollect: @escaping @MainActor () -> Bool = { false },
        latest: @escaping @MainActor () async -> RosterRegistration? = { nil }
    ) {
        self.registration = registration
        self.sessions = sessions
        self.canCollect = canCollect
        self.latest = latest
    }

    /// «Cobrar $250»: cuánto falta, si se le puede cobrar aquí.
    public var collectCents: Int? {
        guard registration.paymentState == .pending, registration.amountDueCents > 0, canCollect() else { return nil }
        return registration.amountDueCents
    }

    /// Vuelve a leerlo de la lista guardada (otra pantalla le cobró o la actualizó).
    public func refresh() async {
        if let fresh = await latest(), fresh.id == registration.id {
            registration = fresh
        }
    }

    public var title: String {
        registration.contactName.isEmpty ? "Sin nombre" : registration.contactName
    }

    /// «Cancelado»; `nil` si está confirmado o apartado.
    public var status: String? { registration.status.notice }

    /// «Pagado», «Falta pagar $250».
    public var payment: String {
        registration.paymentState.text(amountDueCents: registration.amountDueCents)
    }

    public var paymentNeedsAttention: Bool { registration.paymentState.needsAttention }

    /// «Función del sábado 12 de diciembre, 6:00 p.m.» o «Todo el evento».
    public var session: String {
        guard let sessionId = registration.sessionId else { return "Todo el evento" }
        return sessions.first { $0.id == sessionId }.map(StaffText.session) ?? "Una función del evento"
    }

    /// «Celular que termina en 4567».
    public var phone: String? {
        registration.phoneLast4.map { "Celular que termina en \($0)" }
    }

    public var people: [Person] {
        registration.attendees.map { attendee in
            let pass = registration.tickets.first { $0.attendeeId == attendee.id }
            return Person(
                id: attendee.id,
                name: attendee.name.isEmpty ? "Sin nombre" : attendee.name,
                isActive: attendee.isActive,
                pass: pass.map { $0.status == .active ? "Pase activo" : "Pase anulado" },
                checkins: registration.checkins.filter { $0.attendeeId == attendee.id }.map(Self.checkin),
                credentials: registration.credentials.filter { $0.attendeeId == attendee.id }.map { "\($0.kind.title) entregado" }
            )
        }
    }

    /// Los boletos del registro (uno por registro, que cubre a todos): «Boleto activo».
    public var registrationTickets: [String] {
        registration.tickets.filter { $0.attendeeId == nil }.map { $0.status == .active ? "Boleto activo" : "Boleto anulado" }
    }

    static func checkin(_ checkin: RosterCheckin) -> String {
        var parts = ["Entró el \(StaffText.momentInSentence(checkin.scannedAt))"]
        if let point = checkin.point, !point.isEmpty { parts.append(point) }
        if !checkin.scannedBy.isEmpty { parts.append(checkin.scannedBy) }
        return parts.joined(separator: " · ")
    }
}
