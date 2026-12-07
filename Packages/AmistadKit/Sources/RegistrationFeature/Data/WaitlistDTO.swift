import AmistadAPI
import AmistadCore
import Foundation

/// Una entrada de la lista de espera, como la traen `WaitlistEntries`, `JoinWaitlist` y `LeaveWaitlist`.
struct WaitlistEntryDTO: Decodable, Sendable {
    let id: String
    let eventId: String
    let sessionId: String?
    let partySize: Int
    let status: String
    let position: Int?
    let offerExpiresAt: Date?

    func toDomain() -> WaitlistEntry {
        WaitlistEntry(
            id: id,
            eventId: eventId,
            sessionId: sessionId,
            partySize: partySize,
            status: WaitlistEntry.Status(apiValue: status),
            position: position,
            offerExpiresAt: offerExpiresAt
        )
    }
}

/// Respuesta de `WaitlistEntries`.
struct WaitlistEntriesResponse: Decodable, Sendable {
    let waitlistEntries: [WaitlistEntryDTO]
}

/// Respuesta de `LeaveWaitlist`.
struct LeaveWaitlistResponse: Decodable, Sendable {
    let leaveWaitlist: WaitlistEntryDTO
}

/// Respuesta de `JoinWaitlist`.
struct JoinWaitlistResponse: Decodable, Sendable {
    let joinWaitlist: JoinWaitlistResultDTO
}

/// La unión `JoinWaitlistResult`: se lee por `__typename`.
enum JoinWaitlistResultDTO: Decodable, Sendable {
    case entry(WaitlistEntryDTO)
    case alreadyOnWaitlist(entryId: String?)
    case eventNotOpen(message: String)
    case partyTooLarge(maxPartySize: Int)
    case notAvailable(reason: String, message: String)
    /// Un resultado que esta versión de la app no conoce.
    case unknown(String)

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case message, waitlistEntryId, maxPartySize, reason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typename = try container.decode(String.self, forKey: .typename)
        switch typename {
        case "WaitlistEntry":
            self = .entry(try WaitlistEntryDTO(from: decoder))
        case "AlreadyOnWaitlist":
            self = .alreadyOnWaitlist(entryId: try container.decodeIfPresent(String.self, forKey: .waitlistEntryId))
        case "EventNotOpen":
            self = .eventNotOpen(message: try container.decode(String.self, forKey: .message))
        case "PartyTooLarge":
            self = .partyTooLarge(maxPartySize: try container.decode(Int.self, forKey: .maxPartySize))
        case "WaitlistNotAvailable":
            self = .notAvailable(
                reason: try container.decode(String.self, forKey: .reason),
                message: try container.decode(String.self, forKey: .message)
            )
        default:
            self = .unknown(typename)
        }
    }

    func toDomain() throws -> JoinWaitlistOutcome {
        switch self {
        case .entry(let entry):
            return .joined(entry.toDomain())
        case .alreadyOnWaitlist(let entryId):
            return .alreadyOnWaitlist(entryId: entryId)
        case .eventNotOpen(let message):
            return .eventNotOpen(message: message)
        case .partyTooLarge(let maxPartySize):
            return .partyTooLarge(maxPartySize: maxPartySize)
        case .notAvailable(let reason, let message):
            return .notAvailable(WaitlistUnavailable(apiValue: reason), message: message)
        case .unknown(let typename):
            throw APIError.decoding("JoinWaitlistResult desconocido: \(typename)")
        }
    }
}

/// Respuesta de `WaitlistEvent`: el evento de una entrada.
struct WaitlistEventResponse: Decodable, Sendable {
    let event: EventDTO

    struct EventDTO: Decodable, Sendable {
        let id: String
        let startsOn: DayDTO
        let endsOn: DayDTO
        let status: String
        let title: LocalizedTextDTO
        let sessions: [SessionDTO]

        struct SessionDTO: Decodable, Sendable {
            let id: String
            let startsAt: Date
        }

        func toDomain() -> WaitlistEvent {
            WaitlistEvent(
                event: RegisteredEvent(
                    id: id,
                    title: title.toDomain(),
                    startsOn: startsOn.value,
                    endsOn: endsOn.value,
                    cancelled: status == "cancelled"
                ),
                sessionStarts: Dictionary(sessions.map { ($0.id, $0.startsAt) }, uniquingKeysWith: { first, _ in first })
            )
        }
    }
}
