import AmistadCore
import Foundation
import Observation

/// «Anotarme en la lista de espera», en una hoja: la función llena (si el evento tiene funciones) y cuántos
/// lugares, hasta el máximo por registro. Cada respuesta de `joinWaitlist` tiene su texto.
@MainActor
@Observable
public final class WaitlistJoinViewModel {
    public let eventTitle: String
    /// Las funciones a cuya lista se puede entrar: las llenas, o todas las próximas si el evento ya está lleno por
    /// su cupo total (la API calcula el lugar de cada función solo con el cupo de la función). Vacía si el evento
    /// no tiene funciones.
    public let sessions: [SessionOption]
    /// Con una sola función, cuál: «Función del viernes 18 de diciembre, 6:00 p.m.».
    public let sessionText: String?
    public private(set) var sessionId: String?
    /// Cuántos lugares se piden.
    public private(set) var partySize = 1
    /// El máximo de lugares que se pueden pedir: el de un registro. La API puede corregirlo (`partyTooLarge`).
    public private(set) var maxPartySize: Int
    public private(set) var isJoining = false
    /// Por qué no se pudo, con su texto.
    public private(set) var problem: String?
    /// Ya no tiene caso volver a intentar (no hay lista, el registro cerró): solo se cierra.
    public private(set) var isBlocked = false

    private let event: Event
    private let repository: any WaitlistRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let joined: @MainActor (WaitlistEntry?) -> Void
    private let generation: Int

    /// Sin límite por registro, se pueden pedir hasta estos lugares.
    static let defaultMaximum = 10

    /// - Parameters:
    ///   - sessionId: la función, si ya se eligió (desde el registro, cuando no alcanzan los lugares); entonces es
    ///     la única que se ofrece.
    ///   - partySize: cuántos lugares pedir de entrada.
    ///   - joined: entró a la lista (con su entrada), o ya estaba (`nil`): la barra se actualiza y la hoja se
    ///     cierra.
    public init(
        event: Event,
        repository: any WaitlistRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        now: Date = Date(),
        sessionId chosen: String? = nil,
        partySize: Int = 1,
        joined: @escaping @MainActor (WaitlistEntry?) -> Void
    ) {
        self.event = event
        self.repository = repository
        self.session = session
        self.changes = changes
        self.joined = joined
        generation = session.generation
        eventTitle = event.card.title.localized
        maxPartySize = max(1, event.rules.registration.maxPartySize ?? Self.defaultMaximum)
        let upcoming = event.upcomingSessions(now: now)
        let eventFull = (event.rules.registration.available ?? 1) <= 0
        let offered = if let chosen {
            upcoming.filter { $0.id == chosen }
        } else {
            eventFull ? upcoming : upcoming.filter { $0.availability == .full }
        }
        sessions = offered.map(SessionOption.init)
        sessionId = offered.count == 1 ? offered.first?.id : nil
        sessionText = offered.count == 1 ? offered.first.map { Fmt.session($0.startsAt) } : nil
        self.partySize = min(max(1, partySize), maxPartySize)
    }

    /// «Para 3 personas».
    public var partySizeText: String { "Para \(Fmt.people(partySize))" }

    public func selectSession(_ id: String) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        sessionId = id
    }

    public func setPartySize(_ size: Int) {
        partySize = min(max(1, size), maxPartySize)
    }

    /// Se puede pedir: con la función elegida (si hay funciones) y sin otra petición en camino.
    public var canJoin: Bool {
        !isJoining && !isBlocked && session.isSignedIn && session.generation == generation
            && (event.sessions.isEmpty || sessionId != nil)
    }

    public func join() async {
        guard canJoin else { return }
        isJoining = true
        problem = nil
        defer { isJoining = false }
        let request = JoinWaitlistRequest(eventId: event.id, sessionId: event.sessions.isEmpty ? nil : sessionId, partySize: partySize)
        do {
            let outcome = try await repository.join(request)
            guard session.generation == generation else { return }
            switch outcome {
            case .joined(let entry):
                changes.record()
                joined(entry)
            case .alreadyOnWaitlist:
                // Ya estaba (otro teléfono de la familia, u otro intento): la barra vuelve a cargar y lo dice.
                changes.record()
                joined(nil)
            case .eventNotOpen(let message):
                isBlocked = true
                problem = message.isEmpty ? "El registro no está abierto." : Fmt.sentence(message)
            case .partyTooLarge(let maximum):
                maxPartySize = max(1, maximum)
                partySize = min(partySize, maxPartySize)
                problem = "Puedes pedir hasta \(maximum == 1 ? "1 lugar" : "\(maximum) lugares")."
            case .notAvailable(let reason, let message):
                problem = Self.text(for: reason, message: message)
                isBlocked = reason != .unknown
            }
        } catch {
            guard session.generation == generation else { return }
            problem = "No pudimos anotarte. \(AppError(error).message)"
        }
    }

    static func text(for reason: WaitlistUnavailable, message: String) -> String {
        switch reason {
        case .disabled:
            return "Este evento no tiene lista de espera."
        case .placesAvailable:
            return "Todavía hay lugares para tu grupo: regístrate directamente."
        case .notWaiting:
            return "Esa entrada ya no está en la lista de espera."
        case .noFamily:
            return "La lista de espera es por familia y tu cuenta todavía no tiene una. Pide ayuda en la iglesia para darla de alta."
        case .unknown:
            return message.isEmpty ? "No se puede entrar a la lista de espera." : Fmt.sentence(message)
        }
    }
}
