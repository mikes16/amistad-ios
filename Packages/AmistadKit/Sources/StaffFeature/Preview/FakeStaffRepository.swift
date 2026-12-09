import AmistadCore
import Foundation

public extension StaffProfile {
    /// Daniel, con Entrada y Taquilla en la Obra de Navidad (una función) y Totales en el congreso.
    static let sample = StaffProfile(
        personId: "p_staff",
        name: "Daniel Ramírez",
        events: [
            StaffEvent(
                id: "ev_play",
                title: LocalizedText(es: "Obra de Navidad"),
                startsOn: CalendarDay(year: 2026, month: 12, day: 12),
                endsOn: CalendarDay(year: 2026, month: 12, day: 12),
                grants: [
                    StaffGrant(id: "g_1", permission: .checkin, dayId: nil, sessionId: "se_1", expiresAt: nil, grantedBy: "Laura Méndez"),
                    StaffGrant(id: "g_2", permission: .boxOffice, dayId: nil, sessionId: nil, expiresAt: nil, grantedBy: "Laura Méndez"),
                ]
            ),
            StaffEvent(
                id: "ev_congress",
                title: LocalizedText(es: "Congreso de familias"),
                startsOn: CalendarDay(year: 2027, month: 1, day: 22),
                endsOn: CalendarDay(year: 2027, month: 1, day: 24),
                grants: [
                    StaffGrant(id: "g_3", permission: .totals, dayId: "d_1", sessionId: nil, expiresAt: nil, grantedBy: "Laura Méndez"),
                ]
            ),
        ],
        accessRequests: [],
        ticketKeys: [TicketKey(keyId: "k1", algorithm: "Ed25519", publicKey: "AAAA", pem: "-----BEGIN PUBLIC KEY-----", isCurrent: true)]
    )

    /// Daniel, con los cuatro permisos en la Obra de Navidad (para las vistas previas de taquilla, totales y equipo).
    static let everything = StaffProfile(
        personId: "p_staff",
        name: "Daniel Ramírez",
        events: [
            StaffEvent(
                id: "ev_play",
                title: LocalizedText(es: "Obra de Navidad"),
                startsOn: CalendarDay(year: 2026, month: 12, day: 12),
                endsOn: CalendarDay(year: 2026, month: 12, day: 12),
                grants: StaffPermission.known.enumerated().map { index, permission in
                    StaffGrant(id: "g_all_\(index)", permission: permission, dayId: nil, sessionId: nil, expiresAt: nil, grantedBy: "Pastor Juan")
                }
            ),
        ],
        accessRequests: [],
        ticketKeys: []
    )

    /// Sin permisos: una solicitud pendiente.
    static let noAccess = StaffProfile(
        personId: "p_new",
        name: "Ana Torres",
        events: [],
        accessRequests: [
            StaffAccessRequest(
                id: "rq_1", eventId: nil, eventTitle: nil, permission: nil, status: .pending,
                createdAt: Date(timeIntervalSince1970: 1_796_000_000), decidedAt: nil
            ),
        ],
        ticketKeys: []
    )
}

public extension StaffAssignment {
    /// La Obra de Navidad, hoy: una función que me toca, con Entrada y Taquilla.
    static let sample = StaffAssignment(
        id: "ev_play",
        title: LocalizedText(es: "Obra de Navidad"),
        startsOn: CalendarDay(year: 2026, month: 12, day: 12),
        endsOn: CalendarDay(year: 2026, month: 12, day: 12),
        cancelled: false,
        ticketing: .perPerson,
        checkinMode: .perSession,
        reentryAllowed: false,
        credentials: [.wristband],
        points: ["Puerta 1", "Puerta 2"],
        grants: StaffProfile.sample.events[0].grants,
        days: [],
        sessions: [
            StaffSession(
                id: "se_1", title: LocalizedText(es: "Auditorio A"),
                startsAt: ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 18)) ?? Date(),
                endsAt: nil, dayId: nil, cancelled: false
            ),
        ]
    )
}

public extension StaffTotals {
    /// Una función de la obra: 240 inscritos, 86 ya llegaron.
    static func sample(eventId: String = "ev_play", at date: Date = Date(timeIntervalSince1970: 1_797_000_000)) -> StaffTotals {
        let row = TotalsRow(
            sessionId: "se_1", dayId: nil, label: "2026-12-12 18:00", registered: 240, arrived: 86, pendingPayment: 12,
            amountDueCents: 300_000,
            payments: [
                TotalsRow.Payments(method: .card, count: 180, amountCents: 4_500_000),
                TotalsRow.Payments(method: .cash, count: 31, amountCents: 1_085_000),
            ],
            credentials: [TotalsRow.Credentials(kind: .wristband, count: 80)]
        )
        return StaffTotals(
            eventId: eventId, checkinMode: .perSession, generatedAt: date,
            total: TotalsRow(
                sessionId: nil, dayId: nil, label: "Total", registered: row.registered, arrived: row.arrived,
                pendingPayment: row.pendingPayment, amountDueCents: row.amountDueCents, payments: row.payments,
                credentials: row.credentials
            ),
            rows: [row]
        )
    }
}

public extension TeamMember {
    /// Yo (Coordinación), Ana con Entrada y Taquilla, y Luis con un permiso vencido.
    static let samples: [TeamMember] = [
        TeamMember(personId: "p_staff", name: "Daniel Ramírez", isMe: true, grants: [
            TeamGrant(id: "g_c", permission: .coordination, dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: false, grantedBy: "Pastor Juan"),
        ]),
        TeamMember(personId: "p_ana", name: "Ana Torres", isMe: false, grants: [
            TeamGrant(id: "g_a1", permission: .checkin, dayId: nil, sessionId: nil, expiresAt: nil, expired: false, editable: true, grantedBy: "Daniel Ramírez"),
            TeamGrant(id: "g_a2", permission: .boxOffice, dayId: nil, sessionId: "se_1", expiresAt: nil, expired: false, editable: true, grantedBy: "Daniel Ramírez"),
        ]),
        TeamMember(personId: "p_luis", name: "Luis Treviño", isMe: false, grants: [
            TeamGrant(
                id: "g_l1", permission: .totals, dayId: nil, sessionId: nil,
                expiresAt: Date(timeIntervalSince1970: 1_790_000_000), expired: true, editable: true, grantedBy: "Laura Méndez"
            ),
        ]),
    ]
}

public extension RosterRegistration {
    /// Unos registros de ejemplo: pagado, con falta de pago y con una persona que ya no va.
    static let samples: [RosterRegistration] = [
        RosterRegistration(
            id: "r_1", status: .confirmed, sessionId: "se_1", contactName: "Jorge Treviño", phoneLast4: "4567",
            paymentState: .paid, amountDueCents: 0,
            attendees: [
                RosterAttendee(id: "a_1", name: "Jorge Treviño", isActive: true),
                RosterAttendee(id: "a_2", name: "Lucía Treviño", isActive: true),
            ],
            tickets: [
                RosterTicket(id: "t_1", kind: .pass, status: .active, codeHash: "h1", attendeeId: "a_1"),
                RosterTicket(id: "t_2", kind: .pass, status: .active, codeHash: "h2", attendeeId: "a_2"),
            ],
            checkins: [], credentials: []
        ),
        RosterRegistration(
            id: "r_2", status: .pendingPayment, sessionId: "se_1", contactName: "Laura Méndez", phoneLast4: "1200",
            paymentState: .pending, amountDueCents: 25000,
            attendees: [
                RosterAttendee(id: "a_3", name: "Laura Méndez", isActive: true),
                RosterAttendee(id: "a_4", name: "Íñigo Méndez", isActive: false),
            ],
            tickets: [], checkins: [], credentials: []
        ),
    ]
}

/// Servidores sin red, para vistas previas y pruebas: mis permisos fijos, los eventos de una fecha, pedir acceso, la
/// lista por páginas (con `since`, lo que se le diga que cambió), subir entradas (todas `accepted`), la taquilla ($350
/// por persona, o lo que se le diga), los totales y el equipo.
public actor FakeStaffRepository: StaffAPI {
    private var profile: StaffProfile
    private var assignmentsByDay: [CalendarDay: [StaffAssignment]]
    private var registrations: [RosterRegistration]
    private var changes: [RosterRegistration] = []
    private var error: (any Error)?
    private var serverTime: Date

    /// Lo que se pidió de la lista, en orden.
    public private(set) var rosterRequests: [(eventId: String, after: String?, since: Date?)] = []
    public private(set) var accessRequests: [(eventId: String?, permission: StaffPermission?)] = []
    public private(set) var searches: [String] = []
    public private(set) var meRequests = 0
    public private(set) var assignmentRequests: [CalendarDay] = []
    /// Los lotes de entradas que se subieron, con su llave.
    public private(set) var batches: [(key: UUID, scans: [DoorScan])] = []
    /// Lo que se cotizó, se vendió y se cobró, en orden, con su llave.
    public private(set) var quotes: [(request: BoxOfficeRequest, expectedTotalCents: Int?)] = []
    public private(set) var sales: [(request: BoxOfficeRequest, expectedTotalCents: Int, payment: DoorPaymentInput, key: UUID)] = []
    public private(set) var payments: [(request: PaymentRequest, key: UUID)] = []
    public private(set) var totalsRequests = 0
    public private(set) var teamRequests = 0
    /// Los conjuntos de permisos que se fijaron.
    public private(set) var permissionSets: [(personId: String, permissions: [PermissionInput])] = []
    /// Lo que contestan la taquilla, los totales y el equipo; `nil`: lo de siempre.
    private var quoteAnswer: BoxOfficeQuoteOutcome?
    private var saleAnswer: BoxOfficeSaleOutcome?
    private var paymentAnswer: PaymentOutcome?
    private var totalsAnswer: StaffTotals?
    private var teamAnswer: [TeamMember] = TeamMember.samples
    /// Lo que contesta `charge(eventId:key:)` por llave; sin respuesta fijada, lo que se vendió o cobró con ella.
    private var chargeAnswers: [UUID: DoorCharge?] = [:]
    public private(set) var chargeRequests: [UUID] = []
    /// Las solicitudes de acceso pendientes de los eventos que coordino.
    private var pendingRequests: [TeamAccessRequest] = TeamAccessRequest.samples
    public private(set) var decisions: [(requestId: String, approved: Bool, permissions: [PermissionInput])] = []
    public private(set) var eventRequests: [String] = []

    public init(
        profile: StaffProfile = .sample,
        assignments: [CalendarDay: [StaffAssignment]] = [CalendarDay(year: 2026, month: 12, day: 12): [.sample]],
        registrations: [RosterRegistration] = RosterRegistration.samples,
        serverTime: Date = Date(timeIntervalSince1970: 1_797_000_000),
        failing: Bool = false
    ) {
        self.profile = profile
        assignmentsByDay = assignments
        self.registrations = registrations
        self.serverTime = serverTime
        error = failing ? AppError(.offline) : nil
    }

    public func setQuote(_ answer: BoxOfficeQuoteOutcome?) { quoteAnswer = answer }
    public func setSale(_ answer: BoxOfficeSaleOutcome?) { saleAnswer = answer }
    public func setPayment(_ answer: PaymentOutcome?) { paymentAnswer = answer }
    public func setTotals(_ answer: StaffTotals?) { totalsAnswer = answer }
    public func setTeam(_ answer: [TeamMember]) { teamAnswer = answer }
    /// Lo que contesta preguntar por esa llave (`nil`: que no ha cobrado).
    public func setCharge(_ answer: DoorCharge?, for key: UUID) { chargeAnswers[key] = .some(answer) }
    public func setAccessRequests(_ requests: [TeamAccessRequest]) { pendingRequests = requests }

    /// Desde ahora todo falla con `error` (`nil`: ya no).
    public func setFailure(_ error: (any Error)?) { self.error = error }
    public func setProfile(_ profile: StaffProfile) { self.profile = profile }
    /// Lo que contesta la lista con `since`.
    public func setChanges(_ changes: [RosterRegistration], serverTime: Date) {
        self.changes = changes
        self.serverTime = serverTime
    }

    public func me() async throws -> StaffProfile {
        meRequests += 1
        if let error { throw error }
        return profile
    }

    public func assignments(on date: CalendarDay) async throws -> [StaffAssignment] {
        assignmentRequests.append(date)
        if let error { throw error }
        return assignmentsByDay[date] ?? []
    }

    /// El evento con lo de todas sus fechas juntas.
    public func event(id: String) async throws -> StaffAssignment {
        eventRequests.append(id)
        if let error { throw error }
        let found = assignmentsByDay.keys.sorted().flatMap { assignmentsByDay[$0] ?? [] }.filter { $0.id == id }
        guard let first = found.first else { throw AppError(.failed, code: "permission_denied") }
        var days: [StaffDay] = []
        var sessions: [StaffSession] = []
        for assignment in found {
            days += assignment.days.filter { day in !days.contains { $0.id == day.id } }
            sessions += assignment.sessions.filter { session in !sessions.contains { $0.id == session.id } }
        }
        return StaffAssignment(
            id: first.id, title: first.title, startsOn: first.startsOn, endsOn: first.endsOn, cancelled: found.contains(where: \.cancelled),
            ticketing: first.ticketing, checkinMode: first.checkinMode, reentryAllowed: first.reentryAllowed,
            credentials: first.credentials, points: first.points, grants: first.grants, days: days, sessions: sessions,
            doorMethods: first.doorMethods, doorPrices: first.doorPrices
        )
    }

    public func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest {
        accessRequests.append((eventId, permission))
        if let error { throw error }
        return StaffAccessRequest(
            id: "rq_\(accessRequests.count)", eventId: eventId, eventTitle: nil, permission: permission,
            status: .pending, createdAt: serverTime, decidedAt: nil
        )
    }

    public func search(eventId: String, query: String) async throws -> [RosterRegistration] {
        searches.append(query)
        if let error { throw error }
        let words = RosterQuery.normalize(query).split(separator: " ").map(String.init)
        return registrations.filter { registration in
            ([registration.contactName] + registration.attendees.map(\.name)).contains { name in
                let normalized = RosterQuery.normalize(name)
                return words.allSatisfy { normalized.contains($0) }
            }
        }
    }

    public func submitCheckins(eventId: String, deviceId: String?, scans: [DoorScan], idempotencyKey: UUID) async throws -> CheckinBatch {
        batches.append((idempotencyKey, scans))
        if let error { throw error }
        let outcomes = scans.flatMap { scan in
            scan.attendeeIds.map {
                CheckinOutcome(
                    clientId: scan.id, attendeeId: $0, result: .accepted, checkinId: "ci_\(scan.id)_\($0)",
                    message: "Entrada registrada.", firstScannedAt: nil, firstScannedBy: nil,
                    replacedLaterScan: false, scannedAtAdjusted: false
                )
            }
        }
        return CheckinBatch(outcomes: outcomes, serverTime: serverTime)
    }

    public func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage {
        rosterRequests.append((eventId, cursor, since))
        if let error { throw error }
        let source = since == nil ? registrations : changes
        let start = cursor.flatMap(Int.init) ?? 0
        let end = min(source.count, start + first)
        return RosterPage(
            registrations: Array(source[start ..< end]),
            endCursor: end < source.count ? String(end) : nil,
            hasNextPage: end < source.count,
            serverTime: serverTime,
            totalCount: source.count
        )
    }

    // MARK: - Taquilla, totales y equipo

    /// $350 por persona.
    public static let doorPriceCents = 35000

    public func quote(_ request: BoxOfficeRequest, expectedTotalCents: Int?) async throws -> BoxOfficeQuoteOutcome {
        quotes.append((request, expectedTotalCents))
        if let error { throw error }
        if let quoteAnswer { return quoteAnswer }
        return .quote(BoxOfficeQuote(
            totalCents: Self.doorPriceCents * request.people.count,
            currency: "MXN",
            lines: request.people.map {
                BoxOfficeQuote.Line(personId: nil, name: $0.name, priceLabel: LocalizedText(es: "Día del evento"), amountCents: Self.doorPriceCents)
            },
            methods: [.cash, .terminal],
            places: request.people.count,
            placesLeft: 20
        ))
    }

    public func sell(
        _ request: BoxOfficeRequest,
        expectedTotalCents: Int,
        payment: DoorPaymentInput,
        idempotencyKey: UUID
    ) async throws -> BoxOfficeSaleOutcome {
        sales.append((request, expectedTotalCents, payment, idempotencyKey))
        if let error { throw error }
        if let saleAnswer { return saleAnswer }
        let number = sales.count
        let attendees = request.people.enumerated().map { RosterAttendee(id: "door_\(number)_a\($0.offset)", name: $0.element.name, isActive: true) }
        let tickets = attendees.map {
            SoldTicket(id: "t_\($0.id)", kind: .pass, status: .active, attendeeId: $0.id, codeHash: "hash-\($0.id)", code: "AMS1.k1.\($0.id)")
        }
        let registration = RosterRegistration(
            id: "r_door_\(number)", status: .confirmed, sessionId: request.sessionId,
            contactName: request.people.first?.name ?? "", phoneLast4: nil, paymentState: expectedTotalCents > 0 ? .paid : .free,
            amountDueCents: 0, attendees: attendees,
            tickets: tickets.map { RosterTicket(id: $0.id, kind: $0.kind, status: $0.status, codeHash: $0.codeHash, attendeeId: $0.attendeeId) },
            checkins: [], credentials: []
        )
        return .sold(BoxOfficeSale(
            totalCents: expectedTotalCents,
            payment: expectedTotalCents > 0
                ? DoorPayment(id: "pay_\(number)", method: payment.method, amountCents: expectedTotalCents, reference: payment.reference, createdAt: serverTime)
                : nil,
            registration: registration,
            tickets: tickets
        ))
    }

    public func recordPayment(_ request: PaymentRequest, idempotencyKey: UUID) async throws -> PaymentOutcome {
        payments.append((request, idempotencyKey))
        if let error { throw error }
        if let paymentAnswer { return paymentAnswer }
        let due = registrations.first { $0.id == request.registrationId }?.amountDueCents ?? request.amountCents
        let left = max(0, due - request.amountCents)
        return .recorded(PaymentRecorded(
            registrationId: request.registrationId,
            status: left == 0 ? .confirmed : .pendingPayment,
            totalCents: due,
            amountPaidCents: due - left,
            balanceDueCents: left,
            payment: DoorPayment(
                id: "pay_\(payments.count)", method: request.payment.method, amountCents: request.amountCents,
                reference: request.payment.reference, createdAt: serverTime
            )
        ))
    }

    public func charge(eventId: String, key: UUID) async throws -> DoorCharge? {
        chargeRequests.append(key)
        if let error { throw error }
        if let answer = chargeAnswers[key] { return answer }
        if let sale = sales.first(where: { $0.key == key }) {
            return DoorCharge(
                operation: .sale, registrationId: "r_door_\((sales.firstIndex { $0.key == key } ?? 0) + 1)", payment: nil,
                limited: false, sale: nil
            ).withPayment(sale.expectedTotalCents > 0 ? sale.expectedTotalCents : nil, method: sale.payment, at: serverTime)
        }
        if let payment = payments.first(where: { $0.key == key }) {
            return DoorCharge(operation: .payment, registrationId: payment.request.registrationId, payment: nil, limited: false)
                .withPayment(payment.request.amountCents, method: payment.request.payment, at: serverTime)
        }
        return nil
    }

    public func totals(eventId: String) async throws -> StaffTotals {
        totalsRequests += 1
        if let error { throw error }
        return totalsAnswer ?? StaffTotals.sample(eventId: eventId, at: serverTime)
    }

    public func team(eventId: String) async throws -> [TeamMember] {
        teamRequests += 1
        if let error { throw error }
        return teamAnswer
    }

    public func setPermissions(eventId: String, personId: String, permissions: [PermissionInput]) async throws -> TeamMember {
        permissionSets.append((personId, permissions))
        if let error { throw error }
        let current = teamAnswer.first { $0.personId == personId }
        let kept = current?.grants.filter { !$0.editable } ?? []
        let member = TeamMember(
            personId: personId,
            name: current?.name ?? "",
            isMe: false,
            grants: kept + permissions.enumerated().map { index, permission in
                TeamGrant(
                    id: "g_set_\(permissionSets.count)_\(index)", permission: permission.permission, dayId: permission.dayId,
                    sessionId: permission.sessionId, expiresAt: permission.expiresAt, expired: false, editable: true,
                    grantedBy: profile.name
                )
            }
        )
        teamAnswer = teamAnswer.map { $0.personId == personId ? member : $0 }
        return member
    }

    public func accessRequests(eventId: String) async throws -> [TeamAccessRequest] {
        if let error { throw error }
        return pendingRequests
    }

    public func approve(requestId: String, permissions: [PermissionInput]) async throws -> AccessDecision {
        decisions.append((requestId, true, permissions))
        if let error { throw error }
        guard let request = pendingRequests.first(where: { $0.id == requestId }) else {
            return .notPending(.approved, message: "Esa solicitud ya se decidió.")
        }
        pendingRequests.removeAll { $0.personId == request.personId }
        let member = TeamMember(
            personId: request.personId, name: request.name, isMe: false,
            grants: permissions.enumerated().map { index, permission in
                TeamGrant(
                    id: "g_ok_\(decisions.count)_\(index)", permission: permission.permission, dayId: permission.dayId,
                    sessionId: permission.sessionId, expiresAt: permission.expiresAt, expired: false, editable: true,
                    grantedBy: profile.name
                )
            }
        )
        teamAnswer = teamAnswer.filter { $0.personId != member.personId } + [member]
        return .approved(request.deciding(.approved, at: serverTime), member: member)
    }

    public func reject(requestId: String) async throws -> AccessDecision {
        decisions.append((requestId, false, []))
        if let error { throw error }
        guard let request = pendingRequests.first(where: { $0.id == requestId }) else {
            return .notPending(.rejected, message: "Esa solicitud ya se decidió.")
        }
        pendingRequests.removeAll { $0.id == requestId }
        return .rejected(request.deciding(.rejected, at: serverTime))
    }
}

extension DoorCharge {
    /// El mismo, con el pago de ese monto (sin pago si es `nil`: una venta sin costo).
    func withPayment(_ amountCents: Int?, method: DoorPaymentInput, at date: Date) -> DoorCharge {
        DoorCharge(
            operation: operation, registrationId: registrationId,
            payment: amountCents.map { DoorPayment(id: "pay_key", method: method.method, amountCents: $0, reference: method.reference, createdAt: date) },
            limited: limited, sale: sale, recorded: recorded
        )
    }
}

public extension TeamAccessRequest {
    /// La misma, ya decidida.
    func deciding(_ status: StaffAccessRequest.Status, at date: Date) -> TeamAccessRequest {
        TeamAccessRequest(
            id: id, personId: personId, name: name, hasAccount: hasAccount, permission: permission, status: status,
            createdAt: createdAt, decidedAt: date
        )
    }

    /// Dos solicitudes de ejemplo: Ernesto pide Entrada; Fernanda, sin cuenta, no dijo qué.
    static let samples: [TeamAccessRequest] = [
        TeamAccessRequest(
            id: "rq_ernesto", personId: "p_ernesto", name: "Ernesto Gil", hasAccount: true, permission: .checkin, status: .pending,
            createdAt: Date(timeIntervalSince1970: 1_796_900_000), decidedAt: nil
        ),
        TeamAccessRequest(
            id: "rq_fernanda", personId: "p_fernanda", name: "Fernanda Ruiz", hasAccount: false, permission: nil, status: .pending,
            createdAt: Date(timeIntervalSince1970: 1_796_950_000), decidedAt: nil
        ),
    ]
}

/// Las listas guardadas en memoria, para vistas previas y pruebas. Un borrado que falla deja la lista marcada: no se
/// entrega hasta que `retryRemovals()` la quite (como `FileRosterStore`).
public actor MemoryRosterStore: RosterStore {
    private var rosters: [String: StoredRoster] = [:]
    private var marked: Set<String> = []
    private var failsRemove = false
    private var failsSave = false
    public private(set) var saves = 0

    public init(_ rosters: [StoredRoster] = []) {
        for roster in rosters { self.rosters[roster.eventId] = roster }
    }

    /// Desde ahora quitar (o guardar) falla, como cuando el sistema no deja.
    public func setFailures(remove: Bool = false, save: Bool = false) {
        failsRemove = remove
        failsSave = save
    }

    /// Lo que no se pudo borrar y quedó marcado.
    public var markedForRemoval: Set<String> { marked }

    public func load(eventId: String) async -> StoredRoster? {
        marked.contains(eventId) ? nil : rosters[eventId]
    }

    public func save(_ roster: StoredRoster) async -> Bool {
        guard !failsSave else { return false }
        saves += 1
        rosters[roster.eventId] = roster
        marked.remove(roster.eventId)
        return true
    }

    public func remove(eventId: String) async -> Bool {
        guard rosters[eventId] != nil else { return true }
        guard !failsRemove else {
            marked.insert(eventId)
            return false
        }
        rosters[eventId] = nil
        marked.remove(eventId)
        return true
    }

    public func eventIds() async -> [String] { rosters.keys.sorted() }

    public func retryRemovals() async -> Bool {
        guard !failsRemove else { return marked.isEmpty }
        for eventId in marked { rosters[eventId] = nil }
        marked = []
        return true
    }
}

/// Los cobros sin confirmar en memoria, para vistas previas y pruebas. Guardar puede fallar (sin espacio), como en un
/// archivo: lo de antes se queda.
public actor MemoryPendingChargeStore: PendingChargeStore {
    private var files: [String: SavedCharge] = [:]
    private var unreadableNow: Set<String> = []
    private var failsSave = false
    public private(set) var saves = 0

    public init(_ charges: [PendingCharge] = []) {
        for charge in charges { files[Self.name(charge.owner, charge.eventId)] = .charge(charge) }
    }

    /// Desde ahora guardar falla (o ya no).
    public func setFailures(save: Bool) {
        failsSave = save
    }

    /// Deja en su lugar algo que esta versión no entiende.
    public func setUnreadable(owner: String, eventId: String) {
        files[Self.name(owner, eventId)] = .unreadable
    }

    /// Desde ahora lo de esa cuenta y evento no se puede leer (o ya sí: `false`), como un archivo antes del primer
    /// desbloqueo.
    public func setUnavailable(_ unavailable: Bool, owner: String, eventId: String) {
        if unavailable { unreadableNow.insert(Self.name(owner, eventId)) } else { unreadableNow.remove(Self.name(owner, eventId)) }
    }

    /// Lo que hay escrito de una cuenta en un evento.
    public func contents(owner: String, eventId: String) -> SavedCharge {
        files[Self.name(owner, eventId)] ?? .none
    }

    public func load(owner: String, eventId: String) async -> SavedCharge {
        guard !unreadableNow.contains(Self.name(owner, eventId)) else { return .unavailable }
        return contents(owner: owner, eventId: eventId)
    }

    public func eventIds(owner: String) async -> [String] {
        files.keys.compactMap { name in
            let parts = name.split(separator: "|", maxSplits: 1).map(String.init)
            return parts.count == 2 && parts[0] == owner ? parts[1] : nil
        }.sorted()
    }

    public func owners() async -> [String] {
        Array(Set(files.keys.compactMap { $0.split(separator: "|", maxSplits: 1).first.map(String.init) })).sorted()
    }

    public func save(_ charge: PendingCharge) async -> Bool {
        guard !failsSave else { return false }
        saves += 1
        files[Self.name(charge.owner, charge.eventId)] = .charge(charge)
        return true
    }

    public func remove(owner: String, eventId: String) async -> Bool {
        files[Self.name(owner, eventId)] = nil
        return true
    }

    private static func name(_ owner: String, _ eventId: String) -> String { "\(owner)|\(eventId)" }
}

/// Las entradas marcadas en memoria, para vistas previas y pruebas. Guardar puede fallar (sin espacio), como en un
/// archivo: lo de antes se queda.
public actor MemoryScanStore: ScanStore {
    private var files: [ScanFileKey: StoredScans] = [:]
    private var failsSave = false
    public private(set) var saves = 0

    public init(_ files: [StoredScans] = []) {
        for file in files { self.files[ScanFileKey(owner: file.owner, eventId: file.eventId)] = file }
    }

    /// Desde ahora guardar falla (o ya no).
    public func setFailures(save: Bool) {
        failsSave = save
    }

    /// Lo que hay escrito de una cuenta en un evento.
    public func contents(owner: String, eventId: String) -> StoredScans? {
        files[ScanFileKey(owner: owner, eventId: eventId)]
    }

    public func load(_ key: ScanFileKey) async -> StoredScans? { files[key] }

    public func save(_ scans: StoredScans) async -> Bool {
        guard !failsSave else { return false }
        saves += 1
        files[ScanFileKey(owner: scans.owner, eventId: scans.eventId)] = scans
        return true
    }

    public func remove(_ key: ScanFileKey) async -> Bool {
        files[key] = nil
        return true
    }

    public func keys() async -> [ScanFileKey] {
        files.keys.sorted { ($0.owner, $0.eventId) < ($1.owner, $1.eventId) }
    }

    /// Lo apartado por no entenderse (las pruebas lo fijan).
    public private(set) var aside: [SetAsideScans] = []
    public private(set) var retriedAside = 0

    public func setAside(_ aside: [SetAsideScans]) {
        self.aside = aside
    }

    public func setAside() async -> [SetAsideScans] { aside }

    public func retrySetAside() async { retriedAside += 1 }

    public func discardSetAside(owner: String) async -> Int {
        let mine = aside.filter { $0.key?.owner == owner }
        aside.removeAll { $0.key?.owner == owner }
        return mine.reduce(0) { $0 + $1.entries }
    }
}

/// Una criptografía de mentira para vistas previas: toda firma vale y la huella es el texto mismo.
public struct PreviewTicketCrypto: TicketCrypto {
    public init() {}
    public func sha256(_ data: Data) -> Data { data }
    public func isValidSignature(_ signature: Data, of message: Data, publicKey: Data) -> Bool { true }
}

/// Mis permisos guardados en memoria, para vistas previas y pruebas. Como `MemoryRosterStore`: un borrado que falla
/// lo deja marcado y no se entrega.
public actor MemoryProfileStore: StaffProfileStore {
    private var stored: StoredStaffProfile?
    private var marked = false
    private var failsRemove = false
    private var failsSave = false

    public init(_ stored: StoredStaffProfile? = nil) {
        self.stored = stored
    }

    public func setFailures(remove: Bool = false, save: Bool = false) {
        failsRemove = remove
        failsSave = save
    }

    /// Lo que hay, se entregue o no.
    public var contents: StoredStaffProfile? { stored }

    public func load() async -> StoredStaffProfile? {
        marked ? nil : stored
    }

    public func save(_ profile: StoredStaffProfile) async -> Bool {
        guard !failsSave else { return false }
        stored = profile
        marked = false
        return true
    }

    public func remove() async -> Bool {
        guard stored != nil else { return true }
        guard !failsRemove else {
            marked = true
            return false
        }
        stored = nil
        marked = false
        return true
    }
}

/// Una sesión de Servidores fija, para vistas previas y pruebas. Como `FixedSession`, y además sale.
@MainActor
public final class FakeStaffSession: StaffAccountSession {
    public var isSignedIn: Bool {
        didSet { generation += 1 }
    }
    public private(set) var generation = 0
    public private(set) var isSigningOut = false
    public var account = "cuenta-1"
    public private(set) var signOuts = 0

    public init(isSignedIn: Bool = true) {
        self.isSignedIn = isSignedIn
    }

    public var accountKey: String? { isSignedIn ? account : nil }

    /// Sale y vuelve a entrar con otra cuenta: otra generación.
    public func switchAccount() {
        generation += 1
        account = "cuenta-\(generation + 1)"
    }

    public func signOut() async {
        signOuts += 1
        isSignedIn = false
    }
}

// MARK: - Vistas previas

public extension StaffEntryViewModel {
    static func preview(signedIn: Bool = true, profile: StaffProfile = .sample) -> StaffEntryViewModel {
        let session = FakeStaffSession(isSignedIn: signedIn)
        let repository = FakeStaffRepository(profile: profile)
        return StaffEntryViewModel(
            repository: repository,
            session: session,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository)
        )
    }
}

public extension TodayViewModel {
    static func preview() -> TodayViewModel {
        TodayViewModel(
            repository: FakeStaffRepository(),
            session: FakeStaffSession(),
            profile: { .sample },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

public extension StaffEventsViewModel {
    static func preview() -> StaffEventsViewModel {
        StaffEventsViewModel(profile: { .sample }, now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() })
    }
}

public extension StaffEventViewModel {
    static func preview(eventId: String = "ev_play") -> StaffEventViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        return StaffEventViewModel(
            eventId: eventId,
            repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository),
            session: session,
            profile: { .sample },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

public extension RosterViewModel {
    static func preview() -> RosterViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        return RosterViewModel(
            eventId: "ev_play",
            title: "Obra de Navidad",
            repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository),
            session: session,
            profile: { .sample },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

public extension RosterEntryViewModel {
    static func preview() -> RosterEntryViewModel {
        RosterEntryViewModel(registration: RosterRegistration.samples[1], sessions: StaffAssignment.sample.sessions)
    }
}

public extension ScannerViewModel {
    static func preview() -> ScannerViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        let now = { @Sendable in ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 17)) ?? Date() }
        let rosters = OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository, now: now)
        let scans = ScanQueue(store: MemoryScanStore(), session: session, repository: repository, rosters: rosters, deviceId: nil, now: now)
        return ScannerViewModel(
            eventId: "ev_play",
            search: RosterViewModel(
                eventId: "ev_play", title: "Obra de Navidad", repository: repository, rosters: rosters, session: session,
                profile: { .sample }, now: now
            ),
            repository: repository,
            rosters: rosters,
            scans: scans,
            session: session,
            profile: { .sample },
            refreshProfile: { false },
            permissionTime: now,
            crypto: PreviewTicketCrypto(),
            isOnline: { true },
            now: now
        )
    }
}

public extension ScanHistoryViewModel {
    static func preview() -> ScanHistoryViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository()
        let scans = ScanQueue(store: MemoryScanStore(), session: session, repository: repository, rosters: nil, deviceId: nil)
        return ScanHistoryViewModel(eventId: "ev_play", scans: scans, session: session, isOnline: { false })
    }
}

public extension PendingCharges {
    /// Sin cobros sin confirmar, en memoria.
    static func preview(session: FakeStaffSession = FakeStaffSession(), repository: FakeStaffRepository = FakeStaffRepository()) -> PendingCharges {
        PendingCharges(
            store: MemoryPendingChargeStore(),
            session: session,
            repository: repository,
            rosters: OfflineRosters(store: MemoryRosterStore(), session: session, repository: repository)
        )
    }
}

public extension BoxOfficeViewModel {
    static func preview() -> BoxOfficeViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository(profile: .everything)
        return BoxOfficeViewModel(
            eventId: "ev_play",
            repository: repository,
            charges: .preview(session: session, repository: repository),
            session: session,
            profile: { .everything },
            isOnline: { true },
            now: { ChurchTime.calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 17)) ?? Date() }
        )
    }
}

public extension CollectPaymentViewModel {
    static func preview() -> CollectPaymentViewModel {
        let session = FakeStaffSession()
        let repository = FakeStaffRepository(profile: .everything)
        return CollectPaymentViewModel(
            eventId: "ev_play",
            registration: RosterRegistration.samples[1],
            charges: .preview(session: session, repository: repository),
            session: session,
            profile: { .everything },
            isOnline: { true }
        )
    }
}

public extension TotalsViewModel {
    static func preview() -> TotalsViewModel {
        TotalsViewModel(eventId: "ev_play", repository: FakeStaffRepository(), session: FakeStaffSession(), profile: { .everything })
    }
}

public extension TeamViewModel {
    static func preview() -> TeamViewModel {
        TeamViewModel(
            eventId: "ev_play",
            repository: FakeStaffRepository(profile: .everything),
            session: FakeStaffSession(),
            profile: { .everything },
            now: { CalendarDay(year: 2026, month: 12, day: 12).date ?? Date() }
        )
    }
}

/// Cuándo entró cada cuenta, en memoria: para vistas previas y pruebas.
public actor MemoryAccountPresence: AccountPresenceStore {
    private var seen: [String: Date]

    public init(_ seen: [String: Date] = [:]) {
        self.seen = seen
    }

    public func load() async -> [String: Date] { seen }

    public func save(_ seen: [String: Date]) async -> Bool {
        self.seen = seen
        return true
    }
}
