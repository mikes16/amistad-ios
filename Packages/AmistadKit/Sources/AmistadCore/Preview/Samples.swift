import Foundation

// Datos de ejemplo para las vistas previas, los repositorios falsos y las pruebas.
// Las fechas son fijas: así las pruebas no dependen del día en que corren.

public enum Sample {
    /// El «ahora» de los ejemplos: sábado 12 de diciembre de 2026, 10:00 a.m. en Saltillo.
    public static let now = Date(timeIntervalSince1970: 1_797_091_200)

    public static func date(_ iso: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso) ?? now
    }

    public static func day(_ iso: String) -> CalendarDay {
        CalendarDay(iso: iso) ?? CalendarDay(now)
    }
}

public extension Announcement {
    static let samples: [Announcement] = [
        Announcement(
            id: "an_1",
            title: LocalizedText(es: "Cambio de horario"),
            body: LocalizedText(es: "Este domingo la segunda reunión empieza a la 1:00 p.m."),
            categoryId: nil,
            categoryName: nil,
            eventId: nil,
            link: "https://somosamistad.org/a/an_1",
            read: false,
            sentAt: Sample.date("2026-12-12T15:00:00Z")
        ),
        Announcement(
            id: "an_2",
            title: LocalizedText(es: "Inscripciones abiertas"),
            body: LocalizedText(es: "Ya puedes registrarte al retiro de jóvenes."),
            categoryId: "c_2",
            categoryName: LocalizedText(es: "Jóvenes"),
            eventId: "ev_2",
            link: "https://somosamistad.org/a/an_2",
            read: true,
            sentAt: Sample.date("2026-12-09T18:00:00Z")
        ),
        Announcement(
            id: "an_3",
            title: LocalizedText(es: "Gracias por servir"),
            body: LocalizedText(es: "Este año sirvieron más de 300 personas."),
            categoryId: nil,
            categoryName: nil,
            eventId: nil,
            link: "https://somosamistad.org/a/an_3",
            read: true,
            sentAt: Sample.date("2026-11-20T18:00:00Z")
        ),
    ]
}

public extension AnnouncementInbox {
    static let sample = AnnouncementInbox(nodes: Announcement.samples, pageInfo: .last, unreadCount: 1)
}

public extension EventCard {
    static let samples: [EventCard] = [
        EventCard(
            id: "ev_1",
            title: LocalizedText(es: "Reunión general", en: "Sunday gathering"),
            summary: nil,
            imageUrl: nil,
            startsOn: Sample.day("2026-12-13"),
            endsOn: Sample.day("2026-12-13"),
            status: .published,
            type: .gathering,
            category: CategoryRef(id: "c_1", name: LocalizedText(es: "Toda la iglesia")),
            location: EventPlace(
                name: LocalizedText(es: "Amistad Saltillo"),
                room: nil,
                address: "Blvd. Ejemplo 100, Saltillo",
                mapsUrl: "https://maps.example.org/amistad"
            ),
            days: [
                EventDay(
                    id: "d_1",
                    date: Sample.day("2026-12-13"),
                    startTime: "11:00",
                    secondStartTime: "13:00",
                    endTime: nil,
                    isGeneralMeeting: true
                ),
            ]
        ),
        EventCard(
            id: "ev_2",
            title: LocalizedText(es: "Retiro de jóvenes"),
            summary: LocalizedText(es: "Tres días para descansar, convivir y escuchar."),
            imageUrl: nil,
            startsOn: Sample.day("2026-12-18"),
            endsOn: Sample.day("2026-12-20"),
            status: .published,
            type: .conference,
            category: CategoryRef(id: "c_2", name: LocalizedText(es: "Jóvenes")),
            location: EventPlace(
                name: LocalizedText(es: "Campamento Arteaga"),
                room: LocalizedText(es: "Salón principal"),
                address: nil,
                mapsUrl: nil
            ),
            days: [
                EventDay(
                    id: "d_2",
                    date: Sample.day("2026-12-18"),
                    startTime: "18:00",
                    secondStartTime: nil,
                    endTime: "22:00",
                    isGeneralMeeting: false
                ),
            ]
        ),
        EventCard(
            id: "ev_3",
            title: LocalizedText(es: "Cena de Navidad"),
            summary: nil,
            imageUrl: nil,
            startsOn: Sample.day("2026-12-23"),
            endsOn: Sample.day("2026-12-23"),
            status: .cancelled,
            type: .simple,
            category: CategoryRef(id: "c_1", name: LocalizedText(es: "Toda la iglesia")),
            location: nil,
            days: []
        ),
    ]
}

public extension MessageSummary {
    static let samples: [MessageSummary] = [
        MessageSummary(
            id: "m_1",
            title: "Una fe que camina",
            kind: .message,
            thumbnailUrl: nil,
            durationSeconds: 2520,
            publishedAt: Sample.date("2026-12-06T19:00:00Z"),
            url: "https://www.youtube.com/watch?v=abc",
            youtubeVideoId: "abc"
        ),
        MessageSummary(
            id: "m_2",
            title: "Paciencia en la prueba",
            kind: .message,
            thumbnailUrl: nil,
            durationSeconds: 2280,
            publishedAt: Sample.date("2026-11-29T19:00:00Z"),
            url: "https://www.youtube.com/watch?v=def",
            youtubeVideoId: "def"
        ),
    ]
}

public extension GroupSummary {
    static let samples: [GroupSummary] = [
        GroupSummary(
            id: "g_1",
            name: "Matrimonios Norte",
            type: .smallGroup,
            zone: "Norte",
            weekday: 3,
            time: "20:00",
            place: nil,
            leaderName: "Familia Garza"
        ),
        GroupSummary(
            id: "g_2",
            name: "Alabanza",
            type: .ministry,
            zone: nil,
            weekday: 4,
            time: "19:30",
            place: nil,
            leaderName: nil
        ),
    ]
}

public extension Me {
    static let sample = Me(
        personId: "p_1",
        name: "Ana Lucía Torres",
        email: "ana@example.org",
        phone: nil,
        birthDate: CalendarDay(year: 1990, month: 5, day: 14),
        language: .es,
        hasStaffAccess: true,
        hasPanelAccess: false
    )
}

public extension MyRegistration {
    static let samples: [MyRegistration] = [
        MyRegistration(
            id: "r_1",
            status: .confirmed,
            balanceDue: 0,
            event: RegisteredEvent(
                id: "ev_2",
                title: LocalizedText(es: "Retiro de jóvenes"),
                startsOn: Sample.day("2026-12-18"),
                endsOn: Sample.day("2026-12-20"),
                cancelled: false
            ),
            tickets: [
                TicketSummary(
                    id: "t_1",
                    kind: .ticket,
                    status: .active,
                    code: "AMS1.k.r1.s",
                    sessionStartsAt: Sample.date("2026-12-19T00:00:00Z")
                ),
                TicketSummary(id: "t_2", kind: .pass, status: .active, code: "AMS1.k.r2.s", sessionStartsAt: nil),
            ],
            attendees: [Attendee(personId: "p_1", isActive: true), Attendee(personId: "p_2", isActive: true)]
        ),
        MyRegistration(
            id: "r_2",
            status: .pendingPayment,
            balanceDue: 25000,
            event: RegisteredEvent(
                id: "ev_4",
                title: LocalizedText(es: "Congreso de mujeres"),
                startsOn: Sample.day("2027-01-16"),
                endsOn: Sample.day("2027-01-17"),
                cancelled: false
            ),
            tickets: [],
            payBy: Sample.date("2026-12-16T06:00:00Z"),
            attendees: [Attendee(personId: "p_1", isActive: true), Attendee(personId: "p_2", isActive: true)]
        ),
    ]
}

public extension RemoteConfig {
    static let sample = RemoteConfig(
        version: 1,
        maintenance: Maintenance(active: false, message: nil),
        update: nil,
        features: Features(
            familySharing: true,
            giving: true,
            groups: true,
            guestRegistration: true,
            registration: true,
            wallet: false
        ),
        home: HomeConfig(
            sections: [],
            shortcuts: [
                HomeShortcut(icon: "gift", link: "https://somosamistad.org/dar", label: LocalizedText(es: "Dar", en: "Give")),
                HomeShortcut(icon: "info", link: "https://somosamistad.org/conoce", label: LocalizedText(es: "Quiénes somos")),
            ]
        ),
        texts: LegalTexts(
            privacyUrl: "https://somosamistad.org/privacidad",
            termsUrl: "https://somosamistad.org/terminos",
            supportPhone: nil
        )
    )
}

public extension Event {
    /// Un congreso de pago: se aparta y se paga en taquilla. Con agenda, invitados y «Qué incluye».
    static let retreat = Event(
        card: EventCard.samples[1],
        description: LocalizedText(es: "Tres días para descansar, convivir y escuchar. Incluye hospedaje y comidas."),
        agenda: [
            AgendaItem(
                id: "ag_1",
                title: LocalizedText(es: "Bienvenida"),
                speaker: nil,
                room: LocalizedText(es: "Salón principal"),
                startsAt: Sample.date("2026-12-19T00:00:00Z"),
                dayId: "d_2",
                sort: 1
            ),
            AgendaItem(
                id: "ag_2",
                title: LocalizedText(es: "Una fe que camina"),
                speaker: "Pastor Daniel Garza",
                room: nil,
                startsAt: Sample.date("2026-12-19T01:30:00Z"),
                dayId: "d_2",
                sort: 2
            ),
        ],
        guests: [
            EventGuest(id: "gu_1", name: "Daniel Garza", from: "Monterrey", photoUrl: nil, sort: 1),
        ],
        sessions: [],
        rules: EventRules(
            registration: RegistrationRules(
                enabled: true,
                open: true,
                opensAt: nil,
                closesAt: Sample.date("2026-12-17T06:00:00Z"),
                capacity: 120,
                available: 8,
                maxPartySize: 4,
                waitlist: true
            ),
            payment: PaymentRules(
                methods: [.card, .cash],
                payLater: PayLaterRules(enabled: true, payBy: Sample.date("2026-12-16T06:00:00Z"), deposit: .none)
            ),
            pricing: PricingRules(
                badge: LocalizedText(es: "Anticipado"),
                tiers: [
                    PriceTier(
                        id: "tier_1",
                        label: LocalizedText(es: "Anticipado"),
                        amount: 25000,
                        current: true,
                        kind: .advance,
                        channel: .any,
                        ageMin: nil,
                        ageMax: nil
                    ),
                    PriceTier(
                        id: "tier_2",
                        label: LocalizedText(es: "Niños"),
                        amount: 0,
                        current: true,
                        kind: .child,
                        channel: .any,
                        ageMin: 0,
                        ageMax: 5
                    ),
                ]
            ),
            display: DisplayRules(
                blocks: [.agenda, .guests, .included],
                included: [LocalizedText(es: "Hospedaje dos noches"), LocalizedText(es: "Comidas")]
            )
        )
    )

    /// Una obra gratuita con dos funciones.
    static let play = Event(
        card: EventCard(
            id: "ev_5",
            title: LocalizedText(es: "Obra de Navidad"),
            summary: LocalizedText(es: "La historia de siempre, contada por los niños."),
            imageUrl: nil,
            startsOn: Sample.day("2026-12-19"),
            endsOn: Sample.day("2026-12-19"),
            status: .published,
            type: .ticketed,
            category: CategoryRef(id: "c_1", name: LocalizedText(es: "Toda la iglesia")),
            location: EventPlace(
                name: LocalizedText(es: "Iglesia"),
                room: LocalizedText(es: "Auditorio A"),
                address: "Blvd. Ejemplo 100, Saltillo",
                mapsUrl: "https://maps.example.org/amistad"
            ),
            days: [
                EventDay(
                    id: "d_5",
                    date: Sample.day("2026-12-19"),
                    startTime: "18:00",
                    secondStartTime: "20:00",
                    endTime: nil,
                    isGeneralMeeting: false,
                    note: LocalizedText(es: "Llega 15 minutos antes.")
                ),
            ]
        ),
        description: nil,
        agenda: [],
        guests: [],
        sessions: [
            EventSession(
                id: "se_1",
                title: nil,
                room: LocalizedText(es: "Auditorio A"),
                startsAt: Sample.date("2026-12-20T00:00:00Z"),
                endsAt: nil,
                dayId: "d_5",
                capacity: 300,
                available: 120,
                isCancelled: false
            ),
            EventSession(
                id: "se_2",
                title: nil,
                room: LocalizedText(es: "Auditorio A"),
                startsAt: Sample.date("2026-12-20T02:00:00Z"),
                endsAt: nil,
                dayId: "d_5",
                capacity: 300,
                available: 0,
                isCancelled: false
            ),
        ],
        rules: EventRules(
            registration: RegistrationRules(
                enabled: true,
                open: true,
                opensAt: nil,
                closesAt: nil,
                capacity: nil,
                available: nil,
                maxPartySize: nil,
                waitlist: false
            ),
            payment: PaymentRules(methods: [], payLater: PayLaterRules(enabled: false, payBy: nil, deposit: .none)),
            pricing: PricingRules(badge: nil, tiers: []),
            display: DisplayRules(blocks: [.sessions], included: [])
        )
    )
}
