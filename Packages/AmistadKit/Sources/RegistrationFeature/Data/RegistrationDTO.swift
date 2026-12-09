import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Family`.
struct FamilyResponse: Decodable, Sendable {
    let me: MeDTO
    let family: FamilyDTO?

    struct MeDTO: Decodable, Sendable {
        let personId: String
    }

    struct FamilyDTO: Decodable, Sendable {
        let members: [MemberDTO]
    }

    struct MemberDTO: Decodable, Sendable {
        let personId: String
        let name: String
        let role: String
        let relationship: String
        let birthDate: DayDTO?
    }

    /// Los miembros, yo primero y los demás en el orden de la familia. Sin familia, nadie: la API no
    /// registraría a nadie.
    func toDomain() -> [FamilyMember] {
        let members = (family?.members ?? []).map {
            FamilyMember(
                personId: $0.personId,
                name: $0.name,
                role: FamilyMember.Role(rawValue: $0.role) ?? .unknown,
                relationship: FamilyMember.Relationship(rawValue: $0.relationship) ?? .unknown,
                birthDate: $0.birthDate?.value,
                isMe: $0.personId == me.personId
            )
        }
        return members.filter(\.isMe) + members.filter { !$0.isMe }
    }
}

/// Respuesta de `RegistrationQuote`.
struct QuoteResponse: Decodable, Sendable {
    let registrationQuote: QuoteDTO

    struct QuoteDTO: Decodable, Sendable {
        let lines: [LineDTO]
        let total: Int?
        let deposit: Int
        let paymentMethods: [String]
        let payLaterAllowed: Bool
        let payBy: Date?
        let placesLeft: Int?
        let open: Bool
        /// Desde el 9a; opcionales para leer las respuestas guardadas de antes.
        let blockedReason: String?
        let maxPartySize: Int?

        func toDomain() -> RegistrationQuote {
            RegistrationQuote(
                lines: lines.map {
                    RegistrationQuote.Line(
                        personId: $0.personId,
                        name: $0.name,
                        age: $0.age,
                        amount: $0.amount,
                        tierLabel: $0.priceTierLabel,
                        countsTowardCapacity: $0.countsTowardCapacity
                    )
                },
                total: total,
                deposit: deposit,
                paymentMethods: paymentMethods.map(PaymentMethod.init(apiValue:)),
                payLaterAllowed: payLaterAllowed,
                payBy: payBy,
                placesLeft: placesLeft,
                open: open,
                blockedReason: blockedReason,
                maxPartySize: maxPartySize
            )
        }
    }

    struct LineDTO: Decodable, Sendable {
        let personId: String?
        let name: String
        let age: Int?
        let amount: Int
        let priceTierLabel: String?
        let countsTowardCapacity: Bool
    }
}

/// Respuesta de `MyRegistrations`.
struct MyRegistrationsResponse: Decodable, Sendable {
    let registrations: [RegistrationSummaryDTO]
}

/// Respuesta de `Registration`.
struct RegistrationResponse: Decodable, Sendable {
    let registration: RegistrationDTO
}

/// Respuesta de `CancellationQuote`.
struct CancellationQuoteResponse: Decodable, Sendable {
    let cancellationQuote: QuoteDTO

    struct QuoteDTO: Decodable, Sendable {
        let allowed: Bool
        let reason: String?
        let refund: Int
        let refundPercent: Int

        func toDomain() -> CancellationQuote {
            CancellationQuote(
                allowed: allowed,
                refusal: allowed ? nil : CancellationRefusal(apiValue: reason ?? ""),
                refund: refund,
                refundPercent: refundPercent
            )
        }
    }
}

/// Respuesta de `CreateRegistration`.
struct CreateRegistrationResponse: Decodable, Sendable {
    let createRegistration: CreateRegistrationResultDTO
}

/// Respuesta de `CancelRegistration`.
struct CancelRegistrationResponse: Decodable, Sendable {
    let cancelRegistration: CancelRegistrationResultDTO
}

/// El evento y los boletos de un registro, como los traen la lista y el registro completo.
struct RegisteredEventDTO: Decodable, Sendable {
    let id: String
    let startsOn: DayDTO
    let endsOn: DayDTO
    let cancelled: Bool
    let title: LocalizedTextDTO

    func toDomain() -> RegisteredEvent {
        RegisteredEvent(id: id, title: title.toDomain(), startsOn: startsOn.value, endsOn: endsOn.value, cancelled: cancelled)
    }
}

struct TicketDTO: Decodable, Sendable {
    let id: String
    let kind: String
    let status: String
    let code: String
    let sessionStartsAt: Date?

    func toDomain() -> TicketSummary {
        TicketSummary(
            id: id,
            kind: TicketKind(apiValue: kind),
            status: TicketStatus(apiValue: status),
            code: code,
            sessionStartsAt: sessionStartsAt
        )
    }
}

/// Un registro en la lista de «Mis eventos».
struct RegistrationSummaryDTO: Decodable, Sendable {
    let id: String
    let status: String
    let balanceDue: Int
    let payBy: Date?
    let holdExpiresAt: Date?
    let sessionId: String?
    let sessionCancelled: Bool
    let attendees: [AttendeeDTO]
    let event: RegisteredEventDTO
    let tickets: [TicketDTO]

    struct AttendeeDTO: Decodable, Sendable {
        let personId: String?
        let active: Bool
    }

    func toDomain() -> MyRegistration {
        MyRegistration(
            id: id,
            status: RegistrationStatus(apiValue: status),
            balanceDue: balanceDue,
            event: event.toDomain(),
            tickets: tickets.map { $0.toDomain() },
            payBy: payBy,
            holdExpiresAt: holdExpiresAt,
            sessionId: sessionId,
            attendees: attendees.map { MyRegistration.Attendee(personId: $0.personId, isActive: $0.active) },
            sessionCancelled: sessionCancelled
        )
    }
}

/// Un registro completo.
struct RegistrationDTO: Decodable, Sendable {
    let id: String
    let status: String
    let total: Int
    let amountPaid: Int
    let balanceDue: Int
    let payBy: Date?
    let holdExpiresAt: Date?
    let paymentMethod: String?
    let payment: PaymentDTO?
    let attendees: [AttendeeDTO]
    let terms: TermsDTO
    let tickets: [TicketDTO]
    let event: RegisteredEventDTO
    let sessionId: String?
    let createdAt: Date
    let cancelledAt: Date?
    let cancellationReason: String?
    let sessionCancelled: Bool

    struct AttendeeDTO: Decodable, Sendable {
        let id: String
        let name: String
        let amount: Int
        let active: Bool
        let personId: String?
    }

    struct TermsDTO: Decodable, Sendable {
        let cancelByAttendee: Bool
        let cancellationSteps: [StepDTO]
        let paymentMethods: [String]
        let payLaterEnabled: Bool
        let payBy: Date?
        let depositRefundable: Bool
        let keepsPrice: Bool
    }

    struct StepDTO: Decodable, Sendable {
        let untilHoursBefore: Int
        let refundPercent: Int
    }

    struct PaymentDTO: Decodable, Sendable {
        let id: String
        let status: String
        let amount: Int
        let isDeposit: Bool
        let clientSecret: String?
        let failureReason: String?

        func toDomain() -> RegistrationDetails.Payment {
            RegistrationDetails.Payment(
                id: id,
                status: RegistrationDetails.Payment.Status(apiValue: status),
                amount: amount,
                isDeposit: isDeposit,
                clientSecret: clientSecret,
                failureReason: failureReason
            )
        }
    }

    func toDomain() -> RegistrationDetails {
        RegistrationDetails(
            id: id,
            status: RegistrationStatus(apiValue: status),
            total: total,
            amountPaid: amountPaid,
            balanceDue: balanceDue,
            payBy: payBy,
            holdExpiresAt: holdExpiresAt,
            paymentMethod: paymentMethod.map(PaymentMethod.init(apiValue:)),
            payment: payment?.toDomain(),
            attendees: attendees.map {
                RegistrationDetails.Attendee(id: $0.id, name: $0.name, amount: $0.amount, isActive: $0.active, personId: $0.personId)
            },
            terms: RegistrationDetails.Terms(
                cancelByAttendee: terms.cancelByAttendee,
                cancellationSteps: terms.cancellationSteps.map {
                    RegistrationDetails.CancellationStep(untilHoursBefore: $0.untilHoursBefore, refundPercent: $0.refundPercent)
                },
                paymentMethods: terms.paymentMethods.map(PaymentMethod.init(apiValue:)),
                payLaterEnabled: terms.payLaterEnabled,
                payBy: terms.payBy,
                depositRefundable: terms.depositRefundable,
                keepsPrice: terms.keepsPrice
            ),
            tickets: tickets.map { $0.toDomain() },
            event: event.toDomain(),
            sessionId: sessionId,
            createdAt: createdAt,
            cancelledAt: cancelledAt,
            cancellationReason: cancellationReason.map(RegistrationDetails.CancellationReason.init(apiValue:)),
            sessionCancelled: sessionCancelled
        )
    }
}

/// La unión `CreateRegistrationResult`: se lee por `__typename`.
enum CreateRegistrationResultDTO: Decodable, Sendable {
    case registration(RegistrationDTO)
    case alreadyRegistered(personId: String?, registrationId: String?)
    case eventFull(waitlistAvailable: Bool)
    case eventNotOpen(opensAt: Date?, closesAt: Date?, message: String)
    case holdExpired
    case partyTooLarge(maxPartySize: Int)
    case paymentMethodNotAllowed(allowedMethods: [String], payLaterAllowed: Bool)
    case priceChanged(newTotal: Int)
    /// Un resultado que esta versión de la app no conoce.
    case unknown(String)

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case personId, registrationId, waitlistAvailable, opensAt, closesAt, message, maxPartySize, allowedMethods
        case payLaterAllowed, newTotal
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typename = try container.decode(String.self, forKey: .typename)
        switch typename {
        case "Registration":
            self = .registration(try RegistrationDTO(from: decoder))
        case "AlreadyRegistered":
            self = .alreadyRegistered(
                personId: try container.decodeIfPresent(String.self, forKey: .personId),
                registrationId: try container.decodeIfPresent(String.self, forKey: .registrationId)
            )
        case "EventFull":
            self = .eventFull(waitlistAvailable: try container.decode(Bool.self, forKey: .waitlistAvailable))
        case "EventNotOpen":
            self = .eventNotOpen(
                opensAt: try container.decodeIfPresent(Date.self, forKey: .opensAt),
                closesAt: try container.decodeIfPresent(Date.self, forKey: .closesAt),
                message: try container.decode(String.self, forKey: .message)
            )
        case "HoldExpired":
            self = .holdExpired
        case "PartyTooLarge":
            self = .partyTooLarge(maxPartySize: try container.decode(Int.self, forKey: .maxPartySize))
        case "PaymentMethodNotAllowed":
            self = .paymentMethodNotAllowed(
                allowedMethods: try container.decode([String].self, forKey: .allowedMethods),
                payLaterAllowed: try container.decode(Bool.self, forKey: .payLaterAllowed)
            )
        case "PriceChanged":
            self = .priceChanged(newTotal: try container.decode(Int.self, forKey: .newTotal))
        default:
            self = .unknown(typename)
        }
    }

    func toDomain() throws -> RegistrationOutcome {
        switch self {
        case .registration(let registration):
            return .registered(registration.toDomain())
        case .alreadyRegistered(let personId, let registrationId):
            return .alreadyRegistered(personId: personId, registrationId: registrationId)
        case .eventFull(let waitlistAvailable):
            return .eventFull(waitlistAvailable: waitlistAvailable)
        case .eventNotOpen(let opensAt, let closesAt, let message):
            return .notOpen(opensAt: opensAt, closesAt: closesAt, message: message)
        case .holdExpired:
            return .holdExpired
        case .partyTooLarge(let maxPartySize):
            return .partyTooLarge(maxPartySize: maxPartySize)
        case .paymentMethodNotAllowed(let allowed, let payLaterAllowed):
            return .paymentMethodNotAllowed(allowed: allowed.map(PaymentMethod.init(apiValue:)), payLaterAllowed: payLaterAllowed)
        case .priceChanged(let newTotal):
            return .priceChanged(newTotal: newTotal)
        case .unknown(let typename):
            throw APIError.decoding("CreateRegistrationResult desconocido: \(typename)")
        }
    }
}

/// La unión `CancelRegistrationResult`: se lee por `__typename`.
enum CancelRegistrationResultDTO: Decodable, Sendable {
    case cancelled(refund: Int, registration: RegistrationDTO)
    case notAllowed(reason: String)
    /// Un resultado que esta versión de la app no conoce.
    case unknown(String)

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case refund, registration, reason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typename = try container.decode(String.self, forKey: .typename)
        switch typename {
        case "RegistrationCancellation":
            self = .cancelled(
                refund: try container.decode(Int.self, forKey: .refund),
                registration: try container.decode(RegistrationDTO.self, forKey: .registration)
            )
        case "CancellationNotAllowed":
            self = .notAllowed(reason: try container.decode(String.self, forKey: .reason))
        default:
            self = .unknown(typename)
        }
    }

    func toDomain() throws -> CancellationOutcome {
        switch self {
        case .cancelled(let refund, let registration):
            return .cancelled(refund: refund, registration: registration.toDomain())
        case .notAllowed(let reason):
            return .notAllowed(CancellationRefusal(apiValue: reason))
        case .unknown(let typename):
            throw APIError.decoding("CancelRegistrationResult desconocido: \(typename)")
        }
    }
}

/// Respuesta de `PayRegistration`.
struct PayRegistrationResponse: Decodable, Sendable {
    let payRegistration: PayRegistrationResultDTO
}

/// La unión `PayRegistrationResult`: se lee por `__typename`.
enum PayRegistrationResultDTO: Decodable, Sendable {
    case registration(RegistrationDTO)
    case holdExpired(message: String)
    case paymentFailed(declineCode: String?, message: String)
    case paymentMethodNotAllowed
    case priceChanged(newTotal: Int, newBalanceDue: Int?)
    /// Un resultado que esta versión de la app no conoce.
    case unknown(String)

    private enum CodingKeys: String, CodingKey {
        case typename = "__typename"
        case message, declineCode, newTotal, newBalanceDue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typename = try container.decode(String.self, forKey: .typename)
        switch typename {
        case "Registration":
            self = .registration(try RegistrationDTO(from: decoder))
        case "HoldExpired":
            self = .holdExpired(message: try container.decode(String.self, forKey: .message))
        case "PaymentFailed":
            self = .paymentFailed(
                declineCode: try container.decodeIfPresent(String.self, forKey: .declineCode),
                message: try container.decode(String.self, forKey: .message)
            )
        case "PaymentMethodNotAllowed":
            self = .paymentMethodNotAllowed
        case "PriceChanged":
            self = .priceChanged(
                newTotal: try container.decode(Int.self, forKey: .newTotal),
                newBalanceDue: try container.decodeIfPresent(Int.self, forKey: .newBalanceDue)
            )
        default:
            self = .unknown(typename)
        }
    }

    func toDomain() throws -> PayOutcome {
        switch self {
        case .registration(let registration):
            return .registration(registration.toDomain())
        case .holdExpired(let message):
            return .holdExpired(message: message)
        case .paymentFailed(let declineCode, let message):
            return .paymentFailed(declineCode: declineCode, message: message)
        case .paymentMethodNotAllowed:
            return .paymentMethodNotAllowed
        case .priceChanged(let newTotal, let newBalanceDue):
            return .priceChanged(newTotal: newTotal, newBalanceDue: newBalanceDue)
        case .unknown(let typename):
            throw APIError.decoding("PayRegistrationResult desconocido: \(typename)")
        }
    }
}
