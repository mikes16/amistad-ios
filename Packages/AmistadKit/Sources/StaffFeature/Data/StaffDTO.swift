import AmistadAPI
import AmistadCore
import Foundation

struct PersonRefDTO: Decodable, Sendable {
    let id: String
    let name: String
}

struct GrantDTO: Decodable, Sendable {
    let id: String
    let permission: String
    let dayId: String?
    let sessionId: String?
    let expiresAt: Date?
    let grantedBy: PersonRefDTO

    func toDomain() -> StaffGrant {
        StaffGrant(
            id: id,
            permission: StaffPermission(apiValue: permission),
            dayId: dayId,
            sessionId: sessionId,
            expiresAt: expiresAt,
            grantedBy: grantedBy.name
        )
    }
}

struct AccessRequestDTO: Decodable, Sendable {
    let id: String
    let eventId: String?
    let eventTitle: LocalizedTextDTO?
    let permission: String?
    let status: String
    let createdAt: Date
    let decidedAt: Date?

    func toDomain() -> StaffAccessRequest {
        StaffAccessRequest(
            id: id,
            eventId: eventId,
            eventTitle: eventTitle?.toDomain(),
            permission: permission.map(StaffPermission.init(apiValue:)),
            status: StaffAccessRequest.Status(apiValue: status),
            createdAt: createdAt,
            decidedAt: decidedAt
        )
    }
}

/// Respuesta de `StaffMe`.
struct StaffMeResponse: Decodable, Sendable {
    let staffMe: MeDTO

    struct MeDTO: Decodable, Sendable {
        let person: PersonRefDTO
        let events: [EventDTO]
        let accessRequests: [AccessRequestDTO]
        let ticketKeys: [TicketKeyDTO]
        /// Opcional aquí aunque la API siempre lo manda (9a): las respuestas guardadas de antes no lo traen.
        let serverTime: Date?
    }

    struct EventDTO: Decodable, Sendable {
        let eventId: String
        let title: LocalizedTextDTO
        let startsOn: DayDTO
        let endsOn: DayDTO
        /// Opcional aquí aunque la API siempre lo manda (9c): las respuestas guardadas de antes no lo traen.
        let cancelled: Bool?
        let grants: [GrantDTO]
    }

    struct TicketKeyDTO: Decodable, Sendable {
        let keyId: String
        let algorithm: String
        let publicKey: String
        let pem: String
        let current: Bool
    }

    func toDomain() -> StaffProfile {
        let me = staffMe
        return StaffProfile(
            personId: me.person.id,
            name: me.person.name,
            events: me.events.map {
                StaffEvent(
                    id: $0.eventId,
                    title: $0.title.toDomain(),
                    startsOn: $0.startsOn.value,
                    endsOn: $0.endsOn.value,
                    grants: $0.grants.map { $0.toDomain() },
                    cancelled: $0.cancelled ?? false
                )
            },
            accessRequests: me.accessRequests.map { $0.toDomain() },
            ticketKeys: me.ticketKeys.map {
                TicketKey(keyId: $0.keyId, algorithm: $0.algorithm, publicKey: $0.publicKey, pem: $0.pem, isCurrent: $0.current)
            },
            serverTime: me.serverTime
        )
    }
}

/// Respuesta de `StaffAssignments`.
struct StaffAssignmentsResponse: Decodable, Sendable {
    let staffAssignments: [AssignmentDTO]

    struct AssignmentDTO: Decodable, Sendable {
        let eventId: String
        let title: LocalizedTextDTO
        let startsOn: DayDTO
        let endsOn: DayDTO
        let cancelled: Bool
        let ticketing: String
        let checkinMode: String
        let reentryAllowed: Bool
        let credentials: [String]
        let points: [String]
        let grants: [GrantDTO]
        let days: [DayInfoDTO]
        let sessions: [SessionDTO]
        /// Opcionales aquí aunque la API siempre los manda (9c): las respuestas guardadas de antes no los traen.
        let doorMethods: [String]?
        let doorPrices: [DoorPriceDTO]?

        func toDomain() -> StaffAssignment {
            StaffAssignment(
                id: eventId,
                title: title.toDomain(),
                startsOn: startsOn.value,
                endsOn: endsOn.value,
                cancelled: cancelled,
                ticketing: Ticketing(apiValue: ticketing),
                checkinMode: CheckinMode(apiValue: checkinMode),
                reentryAllowed: reentryAllowed,
                credentials: credentials.map(CredentialKind.init(apiValue:)),
                points: points,
                grants: grants.map { $0.toDomain() },
                days: days.map { StaffDay(id: $0.id, date: $0.date.value, startTime: $0.startTime, endTime: $0.endTime) },
                sessions: sessions.map {
                    StaffSession(id: $0.id, title: $0.title?.toDomain(), startsAt: $0.startsAt, endsAt: $0.endsAt, dayId: $0.dayId, cancelled: $0.cancelled)
                },
                doorMethods: (doorMethods ?? []).map(PaymentMethod.init(apiValue:)),
                doorPrices: (doorPrices ?? []).map {
                    DoorPrice(kind: DoorPrice.Kind(apiValue: $0.kind), label: $0.label.toDomain(), amountCents: $0.amountCents, ageMin: $0.ageMin, ageMax: $0.ageMax)
                }
            )
        }
    }

    struct DoorPriceDTO: Decodable, Sendable {
        let kind: String
        let label: LocalizedTextDTO
        let amountCents: Int
        let ageMin: Int?
        let ageMax: Int?
    }

    struct DayInfoDTO: Decodable, Sendable {
        let id: String
        let date: DayDTO
        let startTime: String?
        let endTime: String?
    }

    struct SessionDTO: Decodable, Sendable {
        let id: String
        let title: LocalizedTextDTO?
        let startsAt: Date
        let endsAt: Date?
        let dayId: String?
        let cancelled: Bool
    }

    func toDomain() -> [StaffAssignment] {
        staffAssignments.map { $0.toDomain() }
    }
}

/// Respuesta de `StaffEvent`: la misma forma que un evento de `StaffAssignments`, con todos sus días y funciones.
struct StaffEventResponse: Decodable, Sendable {
    let staffEvent: StaffAssignmentsResponse.AssignmentDTO

    func toDomain() -> StaffAssignment {
        staffEvent.toDomain()
    }
}

/// Respuesta de `StaffRequestAccess`.
struct StaffRequestAccessResponse: Decodable, Sendable {
    let staffRequestAccess: AccessRequestDTO
}

/// Un registro de la lista, como lo dan `StaffRoster` y `StaffSearch`.
struct RosterRegistrationDTO: Decodable, Sendable {
    let id: String
    let status: String
    let sessionId: String?
    let contactName: String
    let phoneLast4: String?
    let paymentState: String
    let amountDueCents: Int
    let attendees: [AttendeeDTO]
    let tickets: [TicketDTO]
    let checkins: [CheckinDTO]
    let credentials: [CredentialDTO]
    /// Opcionales aquí aunque la API siempre los manda (9c): las respuestas guardadas de antes no los traen.
    let totalCents: Int?
    let paidCents: Int?
    let payBy: Date?

    struct AttendeeDTO: Decodable, Sendable {
        let id: String
        let name: String
        let active: Bool
        let personId: String?
    }

    struct TicketDTO: Decodable, Sendable {
        let id: String
        let kind: String
        let status: String
        let codeHash: String
        let attendeeId: String?
    }

    struct CheckinDTO: Decodable, Sendable {
        let id: String
        let attendeeId: String
        let sessionId: String?
        let dayId: String?
        /// Opcional aquí aunque la API siempre lo manda (9a): las respuestas guardadas de antes no lo traen.
        let mode: String?
        let point: String?
        let scannedAt: Date
        let scannedBy: String
    }

    struct CredentialDTO: Decodable, Sendable {
        let attendeeId: String
        let kind: String
        let deliveredAt: Date
    }

    func toDomain() -> RosterRegistration {
        RosterRegistration(
            id: id,
            status: RegistrationStatus(apiValue: status),
            sessionId: sessionId,
            contactName: contactName,
            phoneLast4: phoneLast4,
            paymentState: StaffPaymentState(apiValue: paymentState),
            amountDueCents: amountDueCents,
            attendees: attendees.map { RosterAttendee(id: $0.id, name: $0.name, isActive: $0.active, personId: $0.personId) },
            tickets: tickets.map { $0.toDomain() },
            checkins: checkins.map {
                RosterCheckin(
                    id: $0.id,
                    attendeeId: $0.attendeeId,
                    sessionId: $0.sessionId,
                    dayId: $0.dayId,
                    point: $0.point,
                    scannedAt: $0.scannedAt,
                    scannedBy: $0.scannedBy,
                    mode: $0.mode.map(CheckinMode.init(apiValue:))
                )
            },
            credentials: credentials.map {
                RosterCredential(attendeeId: $0.attendeeId, kind: CredentialKind(apiValue: $0.kind), deliveredAt: $0.deliveredAt)
            },
            totalCents: totalCents,
            paidCents: paidCents,
            payBy: payBy
        )
    }
}

extension RosterRegistrationDTO.TicketDTO {
    func toDomain() -> RosterTicket {
        RosterTicket(id: id, kind: TicketKind(apiValue: kind), status: TicketStatus(apiValue: status), codeHash: codeHash, attendeeId: attendeeId)
    }
}

/// Respuesta de `StaffRoster`.
struct StaffRosterResponse: Decodable, Sendable {
    let staffRoster: PageDTO

    struct PageDTO: Decodable, Sendable {
        let nodes: [RosterRegistrationDTO]
        let pageInfo: PageInfoDTO
        let serverTime: Date
        /// Opcional aquí aunque la API siempre lo manda (9a): las respuestas guardadas de antes no lo traen.
        let totalCount: Int?
        /// Opcionales aquí aunque la API siempre los manda (9c): las respuestas guardadas de antes no los traen.
        let removed: [RemovalDTO]?
        let fullSyncRequired: Bool?
    }

    struct RemovalDTO: Decodable, Sendable {
        let registrationId: String
        let reason: String
        let sessionId: String?
        let tickets: [RosterRegistrationDTO.TicketDTO]
    }

    func toDomain() -> RosterPage {
        RosterPage(
            registrations: staffRoster.nodes.map { $0.toDomain() },
            endCursor: staffRoster.pageInfo.endCursor,
            hasNextPage: staffRoster.pageInfo.hasNextPage,
            serverTime: staffRoster.serverTime,
            totalCount: staffRoster.totalCount,
            removed: (staffRoster.removed ?? []).map {
                RosterRemoval(
                    registrationId: $0.registrationId, reason: RosterRemoval.Reason(apiValue: $0.reason), sessionId: $0.sessionId,
                    tickets: $0.tickets.map { $0.toDomain() }
                )
            },
            fullSyncRequired: staffRoster.fullSyncRequired ?? false
        )
    }
}

/// Respuesta de `StaffSearch`.
struct StaffSearchResponse: Decodable, Sendable {
    let staffSearch: [RosterRegistrationDTO]
}

struct StaffSubmitCheckinsResponse: Decodable, Sendable {
    let staffSubmitCheckins: PayloadDTO

    struct PayloadDTO: Decodable, Sendable {
        let results: [OutcomeDTO]
        /// Opcional aquí aunque la API siempre lo manda (9a): las respuestas guardadas de antes no lo traen.
        let serverTime: Date?
    }

    struct OutcomeDTO: Decodable, Sendable {
        let clientId: String
        let attendeeId: String?
        let result: String
        let checkinId: String?
        let message: String
        let firstScannedAt: Date?
        let firstScannedBy: String?
        let replacedLaterScan: Bool
        let scannedAtAdjusted: Bool
        let sessionId: String?
        let dayId: String?

        func toDomain() -> CheckinOutcome {
            CheckinOutcome(
                // La API devuelve el `clientId` como lo recibió; el teléfono los guarda en minúsculas.
                clientId: clientId.lowercased(),
                attendeeId: attendeeId,
                result: CheckinOutcome.Result(apiValue: result),
                checkinId: checkinId,
                message: message,
                firstScannedAt: firstScannedAt,
                firstScannedBy: firstScannedBy,
                replacedLaterScan: replacedLaterScan,
                scannedAtAdjusted: scannedAtAdjusted,
                sessionId: sessionId,
                dayId: dayId
            )
        }
    }

    func toDomain() -> CheckinBatch {
        CheckinBatch(outcomes: staffSubmitCheckins.results.map { $0.toDomain() }, serverTime: staffSubmitCheckins.serverTime)
    }
}
