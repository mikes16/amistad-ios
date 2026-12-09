import AmistadAPI
import AmistadCore
import Foundation

/// Un boleto completo, como lo traen `Tickets`, `Ticket` y `ClaimSharedTicket`.
struct MyTicketDTO: Decodable, Sendable {
    let id: String
    let code: String
    let kind: String
    let status: String
    let registrationId: String
    let sessionId: String?
    let sessionStartsAt: Date?
    let shared: Bool
    let holders: [HolderDTO]
    let checkins: [CheckinDTO]
    let event: RegisteredEventDTO

    struct HolderDTO: Decodable, Sendable {
        let attendeeId: String
        let name: String
        let personId: String?
    }

    struct CheckinDTO: Decodable, Sendable {
        let id: String
        let attendeeId: String
        let mode: String
        let scannedAt: Date
        let dayId: String?
        let sessionId: String?
    }

    func toDomain() -> Ticket {
        Ticket(
            id: id,
            code: code,
            kind: TicketKind(apiValue: kind),
            status: TicketStatus(apiValue: status),
            holders: holders.map { Ticket.Holder(attendeeId: $0.attendeeId, name: $0.name, personId: $0.personId) },
            checkins: checkins.map {
                Ticket.Checkin(
                    id: $0.id,
                    attendeeId: $0.attendeeId,
                    mode: CheckinMode(apiValue: $0.mode),
                    scannedAt: $0.scannedAt,
                    dayId: $0.dayId,
                    sessionId: $0.sessionId
                )
            },
            registrationId: registrationId,
            sessionId: sessionId,
            sessionStartsAt: sessionStartsAt,
            shared: shared,
            event: event.toDomain()
        )
    }
}

/// Respuesta de `Tickets`.
struct TicketsResponse: Decodable, Sendable {
    let tickets: [MyTicketDTO]
}

/// Respuesta de `Ticket`.
struct TicketResponse: Decodable, Sendable {
    let ticket: MyTicketDTO
}

/// Respuesta de `ClaimSharedTicket`.
struct ClaimSharedTicketResponse: Decodable, Sendable {
    let claimSharedTicket: MyTicketDTO
}

/// Respuesta de `ShareTicket`.
struct ShareTicketResponse: Decodable, Sendable {
    let shareTicket: ShareLinkDTO

    struct ShareLinkDTO: Decodable, Sendable {
        let url: String
        let expiresAt: Date

        func toDomain() throws -> TicketShareLink {
            guard let url = URL(string: url), url.scheme == "https" else {
                throw APIError.decoding("La dirección para compartir no es válida.")
            }
            return TicketShareLink(url: url, expiresAt: expiresAt)
        }
    }
}

/// Respuesta de `SharedTicket`.
struct SharedTicketResponse: Decodable, Sendable {
    let sharedTicket: SharedTicketDTO

    struct SharedTicketDTO: Decodable, Sendable {
        let code: String
        let kind: String
        let status: String
        let holderNames: [String]
        let sessionStartsAt: Date?
        let expiresAt: Date
        let claimed: Bool
        let mine: Bool
        let event: RegisteredEventDTO

        func toDomain() -> SharedTicket {
            SharedTicket(
                code: code,
                kind: TicketKind(apiValue: kind),
                status: TicketStatus(apiValue: status),
                holderNames: holderNames,
                sessionStartsAt: sessionStartsAt,
                event: event.toDomain(),
                expiresAt: expiresAt,
                claimed: claimed,
                mine: mine
            )
        }
    }
}

/// Los boletos guardados en el teléfono, en el archivo de `FileTicketStore`. Es el formato del archivo, no de la
/// API: si cambia, se sube `version` y lo guardado con la anterior se descarta (la siguiente carga con red lo
/// vuelve a guardar). La versión 1 no llevaba dueño y la 2 no llevaba quién entró: se descartan.
struct StoredTicketsDTO: Codable, Sendable {
    static let currentVersion = 3

    let version: Int
    let savedAt: Date
    /// La llave de la cuenta dueña. `nil` en el archivo vacío que queda si no se pudo borrar: nadie lo lee.
    let owner: String?
    let tickets: [StoredTicket]

    /// Lo que se escribe en lugar del archivo si no se puede quitar: sin dueño y sin boletos.
    static let empty = StoredTicketsDTO(version: currentVersion, savedAt: Date(timeIntervalSince1970: 0), owner: nil, tickets: [])

    private init(version: Int, savedAt: Date, owner: String?, tickets: [StoredTicket]) {
        self.version = version
        self.savedAt = savedAt
        self.owner = owner
        self.tickets = tickets
    }

    struct StoredTicket: Codable, Sendable {
        let id: String
        let code: String
        let kind: String
        let status: String
        let registrationId: String
        let sessionId: String?
        let sessionStartsAt: Date?
        let shared: Bool
        let holders: [StoredHolder]
        let checkins: [StoredCheckin]
        let event: StoredEvent

        struct StoredHolder: Codable, Sendable {
            let attendeeId: String
            let name: String
            let personId: String?
        }

        struct StoredCheckin: Codable, Sendable {
            let id: String
            let attendeeId: String
            let mode: String
            let scannedAt: Date
            let dayId: String?
            let sessionId: String?
        }

        struct StoredEvent: Codable, Sendable {
            let id: String
            let titleEs: String
            let titleEn: String?
            let startsOn: String
            let endsOn: String
            let cancelled: Bool
        }
    }

    init(_ saved: SavedTickets) {
        version = Self.currentVersion
        savedAt = saved.savedAt
        owner = saved.owner
        tickets = saved.tickets.map { ticket in
            StoredTicket(
                id: ticket.id,
                code: ticket.code,
                kind: ticket.kind.rawValue,
                status: ticket.status.rawValue,
                registrationId: ticket.registrationId,
                sessionId: ticket.sessionId,
                sessionStartsAt: ticket.sessionStartsAt,
                shared: ticket.shared,
                holders: ticket.holders.map {
                    StoredTicket.StoredHolder(attendeeId: $0.attendeeId, name: $0.name, personId: $0.personId)
                },
                checkins: ticket.checkins.map {
                    StoredTicket.StoredCheckin(
                        id: $0.id,
                        attendeeId: $0.attendeeId,
                        mode: $0.mode.rawValue,
                        scannedAt: $0.scannedAt,
                        dayId: $0.dayId,
                        sessionId: $0.sessionId
                    )
                },
                event: StoredTicket.StoredEvent(
                    id: ticket.event.id,
                    titleEs: ticket.event.title.es,
                    titleEn: ticket.event.title.en,
                    startsOn: ticket.event.startsOn.iso,
                    endsOn: ticket.event.endsOn.iso,
                    cancelled: ticket.event.cancelled
                )
            )
        }
    }

    /// Lo guardado; `nil` si es de otra versión del formato, no tiene dueño o algo no se entiende.
    func toDomain() -> SavedTickets? {
        guard version == Self.currentVersion, let owner else { return nil }
        var result: [Ticket] = []
        for stored in tickets {
            guard let startsOn = CalendarDay(iso: stored.event.startsOn),
                  let endsOn = CalendarDay(iso: stored.event.endsOn) else { return nil }
            result.append(Ticket(
                id: stored.id,
                code: stored.code,
                kind: TicketKind(apiValue: stored.kind),
                status: TicketStatus(apiValue: stored.status),
                holders: stored.holders.map { Ticket.Holder(attendeeId: $0.attendeeId, name: $0.name, personId: $0.personId) },
                checkins: stored.checkins.map {
                    Ticket.Checkin(
                        id: $0.id,
                        attendeeId: $0.attendeeId,
                        mode: CheckinMode(apiValue: $0.mode),
                        scannedAt: $0.scannedAt,
                        dayId: $0.dayId,
                        sessionId: $0.sessionId
                    )
                },
                registrationId: stored.registrationId,
                sessionId: stored.sessionId,
                sessionStartsAt: stored.sessionStartsAt,
                shared: stored.shared,
                event: RegisteredEvent(
                    id: stored.event.id,
                    title: LocalizedText(es: stored.event.titleEs, en: stored.event.titleEn),
                    startsOn: startsOn,
                    endsOn: endsOn,
                    cancelled: stored.event.cancelled
                )
            ))
        }
        return SavedTickets(tickets: result, savedAt: savedAt, owner: owner)
    }
}
