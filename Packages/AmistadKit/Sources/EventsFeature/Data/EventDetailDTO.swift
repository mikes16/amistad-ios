import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `Event`.
struct EventDetailResponse: Decodable, Sendable {
    let event: EventDetailDTO
}

struct EventDetailDTO: Decodable, Sendable {
    let id: String
    let title: LocalizedTextDTO
    let summary: LocalizedTextDTO?
    let description: LocalizedTextDTO?
    let imageUrl: String?
    let startsOn: DayDTO
    let endsOn: DayDTO
    let status: String
    let type: String
    let category: EventDTO.CategoryDTO
    let location: EventDTO.LocationDTO?
    let days: [EventDayDTO]
    let sessions: [SessionDTO]
    let agenda: [AgendaItemDTO]
    let guests: [GuestDTO]
    let rules: RulesDTO

    struct EventDayDTO: Decodable, Sendable {
        let id: String
        let date: DayDTO
        let startTime: String?
        let secondStartTime: String?
        let endTime: String?
        let isGeneralMeeting: Bool
        let note: LocalizedTextDTO?
    }

    struct SessionDTO: Decodable, Sendable {
        let id: String
        let title: LocalizedTextDTO?
        let room: LocalizedTextDTO?
        let startsAt: Date
        let endsAt: Date?
        let dayId: String?
        let capacity: Int?
        let available: Int?
        let cancelledAt: Date?
    }

    struct AgendaItemDTO: Decodable, Sendable {
        let id: String
        let title: LocalizedTextDTO
        let speaker: String?
        let room: LocalizedTextDTO?
        let startsAt: Date?
        let dayId: String?
        let sort: Int
    }

    struct GuestDTO: Decodable, Sendable {
        let id: String
        let name: String
        let from: String?
        let photoUrl: String?
        let sort: Int
    }

    struct RulesDTO: Decodable, Sendable {
        let registration: RegistrationDTO
        let payment: PaymentDTO
        let pricing: PricingDTO
        let display: DisplayDTO

        struct RegistrationDTO: Decodable, Sendable {
            let enabled: Bool
            let open: Bool
            let opensAt: Date?
            let closesAt: Date?
            let capacity: Int?
            let available: Int?
            let maxPartySize: Int?
            let waitlist: Bool
        }

        struct PaymentDTO: Decodable, Sendable {
            let methods: [String]
            let payLater: PayLaterDTO
        }

        struct PayLaterDTO: Decodable, Sendable {
            let enabled: Bool
            let payBy: Date?
            let deposit: DepositDTO
        }

        struct DepositDTO: Decodable, Sendable {
            let type: String
        }

        struct PricingDTO: Decodable, Sendable {
            let badge: LocalizedTextDTO?
            let tiers: [TierDTO]
        }

        struct TierDTO: Decodable, Sendable {
            let id: String
            let label: LocalizedTextDTO
            let amount: Int
            let current: Bool
            let kind: String
            let channel: String
            let ageMin: Int?
            let ageMax: Int?
        }

        struct DisplayDTO: Decodable, Sendable {
            let blocks: [String]
            let included: [LocalizedTextDTO]
        }

        func toDomain() -> EventRules {
            EventRules(
                registration: RegistrationRules(
                    enabled: registration.enabled,
                    open: registration.open,
                    opensAt: registration.opensAt,
                    closesAt: registration.closesAt,
                    capacity: registration.capacity,
                    available: registration.available,
                    maxPartySize: registration.maxPartySize,
                    waitlist: registration.waitlist
                ),
                payment: PaymentRules(
                    methods: payment.methods.map(PaymentMethod.init(apiValue:)),
                    payLater: PayLaterRules(
                        enabled: payment.payLater.enabled,
                        payBy: payment.payLater.payBy,
                        deposit: DepositType(apiValue: payment.payLater.deposit.type)
                    )
                ),
                pricing: PricingRules(
                    badge: pricing.badge?.toDomain(),
                    tiers: pricing.tiers.map {
                        PriceTier(
                            id: $0.id,
                            label: $0.label.toDomain(),
                            amount: $0.amount,
                            current: $0.current,
                            kind: PriceTierKind(apiValue: $0.kind),
                            channel: PriceChannel(apiValue: $0.channel),
                            ageMin: $0.ageMin,
                            ageMax: $0.ageMax
                        )
                    }
                ),
                display: DisplayRules(
                    blocks: display.blocks.map(EventBlock.init(apiValue:)),
                    included: display.included.map { $0.toDomain() }
                )
            )
        }
    }

    func toDomain() -> Event {
        Event(
            card: EventCard(
                id: id,
                title: title.toDomain(),
                summary: summary?.toDomain(),
                imageUrl: imageUrl,
                startsOn: startsOn.value,
                endsOn: endsOn.value,
                status: EventStatus(apiValue: status),
                type: EventType(apiValue: type),
                category: CategoryRef(id: category.id, name: category.name.toDomain()),
                location: location.map {
                    EventPlace(name: $0.name.toDomain(), room: $0.room?.toDomain(), address: $0.address, mapsUrl: $0.mapsUrl)
                },
                days: days.map {
                    EventDay(
                        id: $0.id,
                        date: $0.date.value,
                        startTime: $0.startTime,
                        secondStartTime: $0.secondStartTime,
                        endTime: $0.endTime,
                        isGeneralMeeting: $0.isGeneralMeeting,
                        note: $0.note?.toDomain()
                    )
                }
            ),
            description: description?.toDomain(),
            agenda: agenda.map {
                AgendaItem(
                    id: $0.id,
                    title: $0.title.toDomain(),
                    speaker: $0.speaker,
                    room: $0.room?.toDomain(),
                    startsAt: $0.startsAt,
                    dayId: $0.dayId,
                    sort: $0.sort
                )
            },
            guests: guests.map { EventGuest(id: $0.id, name: $0.name, from: $0.from, photoUrl: $0.photoUrl, sort: $0.sort) },
            sessions: sessions.map {
                EventSession(
                    id: $0.id,
                    title: $0.title?.toDomain(),
                    room: $0.room?.toDomain(),
                    startsAt: $0.startsAt,
                    endsAt: $0.endsAt,
                    dayId: $0.dayId,
                    capacity: $0.capacity,
                    available: $0.available,
                    isCancelled: $0.cancelledAt != nil
                )
            },
            rules: rules.toDomain()
        )
    }
}
