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
                    grants: $0.grants.map { $0.toDomain() }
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
        staffAssignments.map { item in
            StaffAssignment(
                id: item.eventId,
                title: item.title.toDomain(),
                startsOn: item.startsOn.value,
                endsOn: item.endsOn.value,
                cancelled: item.cancelled,
                ticketing: Ticketing(apiValue: item.ticketing),
                checkinMode: CheckinMode(apiValue: item.checkinMode),
                reentryAllowed: item.reentryAllowed,
                credentials: item.credentials.map(CredentialKind.init(apiValue:)),
                points: item.points,
                grants: item.grants.map { $0.toDomain() },
                days: item.days.map { StaffDay(id: $0.id, date: $0.date.value, startTime: $0.startTime, endTime: $0.endTime) },
                sessions: item.sessions.map {
                    StaffSession(id: $0.id, title: $0.title?.toDomain(), startsAt: $0.startsAt, endsAt: $0.endsAt, dayId: $0.dayId, cancelled: $0.cancelled)
                }
            )
        }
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

    struct AttendeeDTO: Decodable, Sendable {
        let id: String
        let name: String
        let active: Bool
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
            attendees: attendees.map { RosterAttendee(id: $0.id, name: $0.name, isActive: $0.active) },
            tickets: tickets.map {
                RosterTicket(
                    id: $0.id,
                    kind: TicketKind(apiValue: $0.kind),
                    status: TicketStatus(apiValue: $0.status),
                    codeHash: $0.codeHash,
                    attendeeId: $0.attendeeId
                )
            },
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
            }
        )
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
    }

    func toDomain() -> RosterPage {
        RosterPage(
            registrations: staffRoster.nodes.map { $0.toDomain() },
            endCursor: staffRoster.pageInfo.endCursor,
            hasNextPage: staffRoster.pageInfo.hasNextPage,
            serverTime: staffRoster.serverTime,
            totalCount: staffRoster.totalCount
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
