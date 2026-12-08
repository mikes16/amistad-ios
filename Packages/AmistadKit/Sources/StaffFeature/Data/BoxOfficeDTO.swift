import AmistadAPI
import AmistadCore
import Foundation

/// Un pago en puerta, como lo da la API (`StaffDoorPayment`).
struct DoorPaymentDTO: Decodable, Sendable {
    let id: String
    let method: String
    let amountCents: Int
    let currency: String
    let reference: String?
    let createdAt: Date

    func toDomain() -> DoorPayment {
        DoorPayment(id: id, method: PaymentMethod(apiValue: method), amountCents: amountCents, reference: reference, createdAt: createdAt)
    }
}

/// Los rechazos que comparten la cotización y la venta en puerta: se leen por `__typename`. `nil` si no es uno de ellos.
enum BoxOfficeRefusalDTO {
    enum Keys: String, CodingKey {
        case typename = "__typename"
        case message, registrationId, maxPartySize, allowedMethods, newTotal
    }

    static func decode(_ typename: String, from container: KeyedDecodingContainer<Keys>) throws -> BoxOfficeRefusal? {
        switch typename {
        case "AlreadyRegistered":
            return .alreadyRegistered(registrationId: try container.decodeIfPresent(String.self, forKey: .registrationId))
        case "EventFull":
            return .eventFull
        case "EventNotOpen":
            return .notOpen(message: try container.decode(String.self, forKey: .message))
        case "PartyTooLarge":
            return .partyTooLarge(maxPartySize: try container.decode(Int.self, forKey: .maxPartySize))
        case "PaymentMethodNotAllowed":
            return .paymentMethodNotAllowed(
                allowed: try container.decode([String].self, forKey: .allowedMethods).map(PaymentMethod.init(apiValue:)),
                message: try container.decode(String.self, forKey: .message)
            )
        case "PriceChanged":
            return .priceChanged(newTotalCents: try container.decode(Int.self, forKey: .newTotal))
        default:
            return nil
        }
    }
}

/// Respuesta de `StaffBoxOfficeQuote`: la unión `StaffBoxOfficeQuoteResult`.
struct StaffBoxOfficeQuoteResponse: Decodable, Sendable {
    let staffBoxOfficeQuote: ResultDTO

    struct LineDTO: Decodable, Sendable {
        let personId: String?
        let name: String
        let priceLabel: LocalizedTextDTO?
        let amountCents: Int
    }

    struct QuoteDTO: Decodable, Sendable {
        let totalCents: Int
        let currency: String
        let lines: [LineDTO]
        let methods: [String]
        let places: Int
        let placesLeft: Int?

        func toDomain() -> BoxOfficeQuote {
            BoxOfficeQuote(
                totalCents: totalCents,
                currency: currency,
                lines: lines.map {
                    BoxOfficeQuote.Line(personId: $0.personId, name: $0.name, priceLabel: $0.priceLabel?.toDomain(), amountCents: $0.amountCents)
                },
                methods: methods.map(PaymentMethod.init(apiValue:)),
                places: places,
                placesLeft: placesLeft
            )
        }
    }

    enum ResultDTO: Decodable, Sendable {
        case quote(QuoteDTO)
        case refused(BoxOfficeRefusal)
        /// Un resultado que esta versión de la app no conoce.
        case unknown(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: BoxOfficeRefusalDTO.Keys.self)
            let typename = try container.decode(String.self, forKey: .typename)
            if typename == "StaffBoxOfficeQuote" {
                self = .quote(try QuoteDTO(from: decoder))
            } else if let refusal = try BoxOfficeRefusalDTO.decode(typename, from: container) {
                self = .refused(refusal)
            } else {
                self = .unknown(typename)
            }
        }
    }

    func toDomain() throws -> BoxOfficeQuoteOutcome {
        switch staffBoxOfficeQuote {
        case .quote(let quote): return .quote(quote.toDomain())
        case .refused(let refusal): return .refused(refusal)
        case .unknown(let typename): throw APIError.decoding("StaffBoxOfficeQuoteResult desconocido: \(typename)")
        }
    }
}

/// Respuesta de `StaffBoxOfficeSale`: la unión `StaffBoxOfficeSaleResult`.
struct StaffBoxOfficeSaleResponse: Decodable, Sendable {
    let staffBoxOfficeSale: ResultDTO

    struct TicketDTO: Decodable, Sendable {
        let id: String
        let kind: String
        let status: String
        let attendeeId: String?
        let codeHash: String
        let code: String
    }

    struct SoldDTO: Decodable, Sendable {
        let totalCents: Int
        let payment: DoorPaymentDTO?
        let registration: RosterRegistrationDTO
        let tickets: [TicketDTO]

        func toDomain() -> BoxOfficeSale {
            BoxOfficeSale(
                totalCents: totalCents,
                payment: payment?.toDomain(),
                registration: registration.toDomain(),
                tickets: tickets.map {
                    SoldTicket(
                        id: $0.id, kind: TicketKind(apiValue: $0.kind), status: TicketStatus(apiValue: $0.status),
                        attendeeId: $0.attendeeId, codeHash: $0.codeHash, code: $0.code
                    )
                }
            )
        }
    }

    enum ResultDTO: Decodable, Sendable {
        case sold(SoldDTO)
        case refused(BoxOfficeRefusal)
        /// Un resultado que esta versión de la app no conoce.
        case unknown(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: BoxOfficeRefusalDTO.Keys.self)
            let typename = try container.decode(String.self, forKey: .typename)
            if typename == "StaffBoxOfficeSold" {
                self = .sold(try SoldDTO(from: decoder))
            } else if let refusal = try BoxOfficeRefusalDTO.decode(typename, from: container) {
                self = .refused(refusal)
            } else {
                self = .unknown(typename)
            }
        }
    }

    func toDomain() throws -> BoxOfficeSaleOutcome {
        switch staffBoxOfficeSale {
        case .sold(let sold): return .sold(sold.toDomain())
        case .refused(let refusal): return .refused(refusal)
        case .unknown(let typename): throw APIError.decoding("StaffBoxOfficeSaleResult desconocido: \(typename)")
        }
    }
}

/// Respuesta de `StaffRecordPayment`: la unión `StaffRecordPaymentResult`.
struct StaffRecordPaymentResponse: Decodable, Sendable {
    let staffRecordPayment: ResultDTO

    struct RecordedDTO: Decodable, Sendable {
        let registrationId: String
        let registrationStatus: String
        let totalCents: Int
        let amountPaidCents: Int
        let balanceDueCents: Int
        let payment: DoorPaymentDTO
    }

    enum ResultDTO: Decodable, Sendable {
        case recorded(RecordedDTO)
        case refused(PaymentRefusal)
        /// Un resultado que esta versión de la app no conoce.
        case unknown(String)

        private enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case message, reason, balanceDue
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let typename = try container.decode(String.self, forKey: .typename)
            switch typename {
            case "StaffPaymentRecorded":
                self = .recorded(try RecordedDTO(from: decoder))
            case "PaymentNotAccepted":
                self = .refused(PaymentRefusal(
                    reason: PaymentRefusal.Reason(apiValue: try container.decode(String.self, forKey: .reason)),
                    balanceDueCents: try container.decode(Int.self, forKey: .balanceDue),
                    message: try container.decode(String.self, forKey: .message)
                ))
            default:
                self = .unknown(typename)
            }
        }
    }

    func toDomain() throws -> PaymentOutcome {
        switch staffRecordPayment {
        case .recorded(let recorded):
            return .recorded(PaymentRecorded(
                registrationId: recorded.registrationId,
                status: RegistrationStatus(apiValue: recorded.registrationStatus),
                totalCents: recorded.totalCents,
                amountPaidCents: recorded.amountPaidCents,
                balanceDueCents: recorded.balanceDueCents,
                payment: recorded.payment.toDomain()
            ))
        case .refused(let refusal):
            return .refused(refusal)
        case .unknown(let typename):
            throw APIError.decoding("StaffRecordPaymentResult desconocido: \(typename)")
        }
    }
}
