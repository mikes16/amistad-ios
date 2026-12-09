import AmistadCore
import Foundation

// Servidores: quien sirve en un evento ve en qué eventos tiene permiso, pide acceso si no lo tiene y lleva en el
// teléfono la lista de asistentes. Los permisos los decide la iglesia desde el panel; la API los revisa en cada
// llamada (`modules/staff/`).

/// Un permiso de Servidores en un evento.
public enum StaffPermission: String, Hashable, Sendable, CaseIterable {
    /// Entrada: la lista, buscar y escanear.
    case checkin
    /// Taquilla: vender y cobrar en puerta.
    case boxOffice = "box_office"
    /// Totales: inscritos, llegadas y pagos.
    case totals
    /// Coordinación: dar y quitar permisos al equipo.
    case coordination
    case unknown

    public init(apiValue: String) {
        self = StaffPermission(rawValue: apiValue) ?? .unknown
    }

    /// «Entrada», «Taquilla»…
    public var title: String {
        switch self {
        case .checkin: "Entrada"
        case .boxOffice: "Taquilla"
        case .totals: "Totales"
        case .coordination: "Coordinación"
        case .unknown: "Otro permiso"
        }
    }

    /// Los que se conocen, en el orden en que se muestran.
    public static let known: [StaffPermission] = [.checkin, .boxOffice, .totals, .coordination]
}

/// Un permiso mío en un evento: para todo el evento, un día o una función, y quizá con vencimiento.
public struct StaffGrant: Identifiable, Hashable, Sendable {
    public let id: String
    public let permission: StaffPermission
    /// Solo en este día.
    public let dayId: String?
    /// Solo en esta función.
    public let sessionId: String?
    /// `nil`: no vence.
    public let expiresAt: Date?
    /// Quién lo dio (su nombre; vacío si no lo tiene).
    public let grantedBy: String
    /// El servidor lo acaba de dar por vigente aunque el reloj del teléfono ya pasó `expiresAt` (el teléfono va
    /// adelantado): cuenta hasta la siguiente respuesta. Ver `StaffProfile.confirmed(at:)`.
    public let inForceUntilNextAnswer: Bool
    /// La hora más tarde que ya se vio con estos permisos (la de la respuesta, o una posterior): se compara contra
    /// `max(hora, notBefore)`, así un reloj movido hacia atrás no revive un permiso vencido.
    public let notBefore: Date?

    public init(
        id: String,
        permission: StaffPermission,
        dayId: String?,
        sessionId: String?,
        expiresAt: Date?,
        grantedBy: String,
        inForceUntilNextAnswer: Bool = false,
        notBefore: Date? = nil
    ) {
        self.id = id
        self.permission = permission
        self.dayId = dayId
        self.sessionId = sessionId
        self.expiresAt = expiresAt?.wholeMilliseconds
        self.grantedBy = grantedBy
        self.inForceUntilNextAnswer = inForceUntilNextAnswer
        self.notBefore = notBefore
    }

    /// Para todo el evento: sin día ni función.
    public var isEventWide: Bool { dayId == nil && sessionId == nil }

    /// Sigue vigente a esa hora del teléfono (la API ya no da los vencidos, pero uno puede vencer con la app abierta
    /// o sin red).
    public func isActive(at date: Date) -> Bool {
        let at = notBefore.map { max(date, $0) } ?? date
        return inForceUntilNextAnswer || (expiresAt.map { $0 > at } ?? true)
    }
}

/// Un precio de taquilla vigente (`doorPrices`).
public struct DoorPrice: Hashable, Sendable {
    /// El tipo de la etapa (`PriceTierKind`).
    public enum Kind: String, Hashable, Sendable {
        case regular, presale, advance, door, child, unknown

        public init(apiValue: String) {
            self = Kind(rawValue: apiValue) ?? .unknown
        }
    }

    public let kind: Kind
    public let label: LocalizedText
    public let amountCents: Int
    /// Edades; `nil` sin mínimo o sin máximo.
    public let ageMin: Int?
    public let ageMax: Int?

    public init(kind: Kind, label: LocalizedText, amountCents: Int, ageMin: Int?, ageMax: Int?) {
        self.kind = kind
        self.label = label
        self.amountCents = amountCents
        self.ageMin = ageMin
        self.ageMax = ageMax
    }
}

/// Un evento donde tengo permisos (`staffMe.events`).
public struct StaffEvent: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let grants: [StaffGrant]
    /// La iglesia canceló el evento: los permisos siguen hasta que los quite, pero no hay a quién dejar pasar ni cobrar.
    public let cancelled: Bool

    public init(id: String, title: LocalizedText, startsOn: CalendarDay, endsOn: CalendarDay, grants: [StaffGrant], cancelled: Bool = false) {
        self.id = id
        self.title = title
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.grants = grants
        self.cancelled = cancelled
    }

    /// Mis permisos vigentes de un tipo.
    public func grants(_ permission: StaffPermission, at date: Date) -> [StaffGrant] {
        grants.filter { $0.permission == permission && $0.isActive(at: date) }
    }

    /// Los tipos de permiso vigentes, en el orden en que se muestran.
    public func permissions(at date: Date) -> [StaffPermission] {
        StaffPermission.known.filter { !grants($0, at: date).isEmpty }
    }

    /// Tengo Entrada: la lista y buscar.
    public func canCheckIn(at date: Date) -> Bool {
        !grants(.checkin, at: date).isEmpty
    }

    /// La huella de mis permisos de Entrada: qué parte del evento alcanzan. Si cambia, la lista guardada ya no es la
    /// que me toca y se baja completa otra vez.
    public func checkinScope(at date: Date) -> String {
        StaffEvent.scope(of: grants(.checkin, at: date))
    }

    /// Tengo un permiso de ese tipo que alcanza la función (o, sin función, el día): uno de todo el evento, el de esa
    /// función o el de su día (`canStaff` en la API).
    public func allows(_ permission: StaffPermission, sessionId: String?, dayId: String?, at date: Date) -> Bool {
        let grants = grants(permission, at: date)
        if grants.contains(where: \.isEventWide) { return true }
        if let sessionId, grants.contains(where: { $0.sessionId == sessionId }) { return true }
        if let dayId, grants.contains(where: { $0.dayId == dayId }) { return true }
        return false
    }

    /// Puedo cobrarle a un registro (Taquilla): uno para todo el evento está en cualquier alcance; uno de una función,
    /// en el de esa función o el de su día (`seesRegistration` en la API). En un evento cancelado, no.
    public func canCollect(sessionId: String?, sessionDayId: String?, at date: Date) -> Bool {
        guard !cancelled else { return false }
        guard sessionId != nil else { return !grants(.boxOffice, at: date).isEmpty }
        return allows(.boxOffice, sessionId: sessionId, dayId: sessionDayId, at: date)
    }

    /// La huella de mis permisos de Entrada vigentes, permiso por permiso: cambia si me quitan, me dan o me devuelven
    /// uno (cada vez que la iglesia cambia un permiso, es otro). Con otra huella, una entrada retenida por desacuerdo
    /// vuelve a mandarse sola.
    public func checkinFingerprint(at date: Date) -> String {
        grants(.checkin, at: date).map(\.id).sorted().joined(separator: ",")
    }

    /// La huella de un conjunto de permisos: todo el evento, o los días y funciones que alcanza.
    public static func scope(of grants: [StaffGrant]) -> String {
        if grants.contains(where: \.isEventWide) { return "event" }
        let parts = Set(grants.compactMap { grant in
            grant.sessionId.map { "session:\($0)" } ?? grant.dayId.map { "day:\($0)" }
        })
        return parts.sorted().joined(separator: ",")
    }
}

/// Una solicitud mía de acceso (`staffRequestAccess`), como la decidió la iglesia.
public struct StaffAccessRequest: Identifiable, Hashable, Sendable {
    public enum Status: String, Hashable, Sendable {
        case pending, approved, rejected, cancelled, unknown

        public init(apiValue: String) {
            self = Status(rawValue: apiValue) ?? .unknown
        }
    }

    public let id: String
    /// `nil`: pedir entrar, sin evento.
    public let eventId: String?
    public let eventTitle: LocalizedText?
    /// `nil` si no dije cuál.
    public let permission: StaffPermission?
    public let status: Status
    public let createdAt: Date
    public let decidedAt: Date?

    public init(
        id: String,
        eventId: String?,
        eventTitle: LocalizedText?,
        permission: StaffPermission?,
        status: Status,
        createdAt: Date,
        decidedAt: Date?
    ) {
        self.id = id
        self.eventId = eventId
        self.eventTitle = eventTitle
        self.permission = permission
        self.status = status
        self.createdAt = createdAt.wholeMilliseconds
        self.decidedAt = decidedAt?.wholeMilliseconds
    }
}

/// Una llave pública para revisar sin red la firma de los códigos de boleto (la usa escanear, en el paso 7b).
public struct TicketKey: Hashable, Sendable {
    public let keyId: String
    /// `Ed25519`.
    public let algorithm: String
    /// La llave cruda de 32 bytes, en base64url.
    public let publicKey: String
    /// La misma llave en PEM (SPKI).
    public let pem: String
    /// Es la que firma los códigos nuevos.
    public let isCurrent: Bool

    public init(keyId: String, algorithm: String, publicKey: String, pem: String, isCurrent: Bool) {
        self.keyId = keyId
        self.algorithm = algorithm
        self.publicKey = publicKey
        self.pem = pem
        self.isCurrent = isCurrent
    }
}

/// Lo que Servidores sabe de mí (`staffMe`): mis permisos por evento, mis solicitudes y las llaves.
public struct StaffProfile: Hashable, Sendable {
    public let personId: String
    /// Vacío si no lo tengo.
    public let name: String
    public let events: [StaffEvent]
    /// Las pendientes y las decididas en los últimos 30 días.
    public let accessRequests: [StaffAccessRequest]
    public let ticketKeys: [TicketKey]
    /// La hora del servidor al contestar (`staffMe.serverTime`), para saber qué tan atrasado o adelantado va el
    /// teléfono. No es parte de los permisos: no se guarda y no cuenta al comparar dos perfiles.
    public let serverTime: Date?

    public init(
        personId: String,
        name: String,
        events: [StaffEvent],
        accessRequests: [StaffAccessRequest],
        ticketKeys: [TicketKey],
        serverTime: Date? = nil
    ) {
        self.personId = personId
        self.name = name
        self.events = events
        self.accessRequests = accessRequests
        self.ticketKeys = ticketKeys
        self.serverTime = serverTime
    }

    public static func == (lhs: StaffProfile, rhs: StaffProfile) -> Bool {
        lhs.personId == rhs.personId && lhs.name == rhs.name && lhs.events == rhs.events
            && lhs.accessRequests == rhs.accessRequests && lhs.ticketKeys == rhs.ticketKeys
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(personId)
        hasher.combine(name)
        hasher.combine(events)
        hasher.combine(accessRequests)
        hasher.combine(ticketKeys)
    }

    /// Tengo algún permiso vigente: entro a la app.
    public func hasAccess(at date: Date) -> Bool {
        events.contains { !$0.permissions(at: date).isEmpty }
    }

    public func event(_ id: String) -> StaffEvent? {
        events.first { $0.id == id }
    }

    /// Los eventos donde tengo Entrada: los únicos cuya lista se guarda.
    public func checkinEventIds(at date: Date) -> Set<String> {
        Set(events.filter { $0.canCheckIn(at: date) }.map(\.id))
    }

    /// La huella de mi Entrada en cada evento donde la tengo (`StaffEvent.checkinScope`): la lista guardada de un
    /// evento que no está, o con otra huella, ya no es la que me toca.
    public func checkinScopes(at date: Date) -> [String: String] {
        Dictionary(uniqueKeysWithValues: events.filter { $0.canCheckIn(at: date) }.map { ($0.id, $0.checkinScope(at: date)) })
    }

    /// La huella de mis permisos de Entrada en cada evento donde la tengo (`StaffEvent.checkinFingerprint`): si cambia, la
    /// lista guardada se baja completa otra vez.
    public func checkinFingerprints(at date: Date) -> [String: String] {
        Dictionary(uniqueKeysWithValues: events.filter { $0.canCheckIn(at: date) }.map { ($0.id, $0.checkinFingerprint(at: date)) })
    }

    /// Los eventos cuya Entrada venció, según el reloj del teléfono, hace más de `interval`: sin respuesta del
    /// servidor, sus listas guardadas se borran pasado ese tiempo.
    public func checkinLapsed(for interval: TimeInterval, at date: Date) -> Set<String> {
        Set(events.filter { event in
            let checkin = event.grants.filter { $0.permission == .checkin }
            guard !checkin.isEmpty, !event.canCheckIn(at: date) else { return false }
            let last = checkin.compactMap(\.expiresAt).max()
            return last.map { date.timeIntervalSince($0) > interval } ?? false
        }.map(\.id))
    }

    /// Lo que el servidor contestó a esa hora del teléfono (la de la respuesta, o la de lo guardado): sus permisos
    /// estaban vigentes (la API no da los vencidos). Uno que el teléfono ya daba por vencido (iba adelantado) sigue en
    /// vigor hasta la siguiente respuesta; los demás vencen con el reloj del teléfono, nunca antes de esa hora.
    public func confirmed(at date: Date) -> StaffProfile {
        mappingGrants { grant in
            StaffGrant(
                id: grant.id, permission: grant.permission, dayId: grant.dayId, sessionId: grant.sessionId,
                expiresAt: grant.expiresAt, grantedBy: grant.grantedBy,
                inForceUntilNextAnswer: grant.expiresAt.map { $0 <= date } ?? false,
                notBefore: date
            )
        }
    }

    /// Los mismos permisos, comparados contra la hora más tarde que ya se vio (`date`), si es más tarde que la que
    /// tenían.
    public func floored(at date: Date) -> StaffProfile {
        mappingGrants { grant in
            StaffGrant(
                id: grant.id, permission: grant.permission, dayId: grant.dayId, sessionId: grant.sessionId,
                expiresAt: grant.expiresAt, grantedBy: grant.grantedBy,
                inForceUntilNextAnswer: grant.inForceUntilNextAnswer,
                notBefore: max(grant.notBefore ?? date, date)
            )
        }
    }

    private func mappingGrants(_ transform: (StaffGrant) -> StaffGrant) -> StaffProfile {
        StaffProfile(
            personId: personId,
            name: name,
            events: events.map { event in
                StaffEvent(id: event.id, title: event.title, startsOn: event.startsOn, endsOn: event.endsOn, grants: event.grants.map(transform))
            },
            accessRequests: accessRequests,
            ticketKeys: ticketKeys,
            serverTime: serverTime
        )
    }

    /// El mismo perfil con una solicitud nueva (o la que ya había, actualizada) al principio.
    public func adding(_ request: StaffAccessRequest) -> StaffProfile {
        StaffProfile(
            personId: personId,
            name: name,
            events: events,
            accessRequests: [request] + accessRequests.filter { $0.id != request.id },
            ticketKeys: ticketKeys,
            serverTime: serverTime
        )
    }
}

/// Qué se entrega en la primera llegada.
public enum CredentialKind: String, Hashable, Sendable {
    case badge, wristband, kit, unknown

    public init(apiValue: String) {
        self = CredentialKind(rawValue: apiValue) ?? .unknown
    }

    /// «Gafete», «Pulsera», «Kit».
    public var title: String {
        switch self {
        case .badge: "Gafete"
        case .wristband: "Pulsera"
        case .kit: "Kit"
        case .unknown: "Otro"
        }
    }
}

/// Qué boleto da el evento.
public enum Ticketing: String, Hashable, Sendable {
    case none
    case perRegistration = "per_registration"
    case perPerson = "per_person"
    case unknown

    public init(apiValue: String) {
        self = Ticketing(rawValue: apiValue) ?? .unknown
    }
}

/// Un día del evento.
public struct StaffDay: Identifiable, Hashable, Sendable {
    public let id: String
    public let date: CalendarDay
    /// «18:00».
    public let startTime: String?
    public let endTime: String?

    public init(id: String, date: CalendarDay, startTime: String?, endTime: String?) {
        self.id = id
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// Una función del evento.
public struct StaffSession: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText?
    public let startsAt: Date
    public let endsAt: Date?
    public let dayId: String?
    public let cancelled: Bool

    public init(id: String, title: LocalizedText?, startsAt: Date, endsAt: Date?, dayId: String?, cancelled: Bool) {
        self.id = id
        self.title = title
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.dayId = dayId
        self.cancelled = cancelled
    }
}

/// Un evento de una fecha donde tengo un permiso que la alcanza (`staffAssignments`): cómo es la entrada y qué
/// días y funciones de esa fecha me tocan.
public struct StaffAssignment: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let cancelled: Bool
    public let ticketing: Ticketing
    public let checkinMode: CheckinMode
    public let reentryAllowed: Bool
    public let credentials: [CredentialKind]
    /// Puntos de entrada o mesas.
    public let points: [String]
    public let grants: [StaffGrant]
    /// Los días de esa fecha dentro de mi alcance.
    public let days: [StaffDay]
    /// Las funciones de esa fecha dentro de mi alcance (también las canceladas). Con `staffEvent`, las de todo el evento.
    public let sessions: [StaffSession]
    /// Las formas de pago que acepta en puerta (efectivo, terminal); vacío si no cobra en puerta.
    public let doorMethods: [PaymentMethod]
    /// Los precios de taquilla vigentes ahora (de adulto y por edad), para saber antes de cotizar si hay precio de niño.
    /// La cotización decide.
    public let doorPrices: [DoorPrice]

    public init(
        id: String,
        title: LocalizedText,
        startsOn: CalendarDay,
        endsOn: CalendarDay,
        cancelled: Bool,
        ticketing: Ticketing,
        checkinMode: CheckinMode,
        reentryAllowed: Bool,
        credentials: [CredentialKind],
        points: [String],
        grants: [StaffGrant],
        days: [StaffDay],
        sessions: [StaffSession],
        doorMethods: [PaymentMethod] = [],
        doorPrices: [DoorPrice] = []
    ) {
        self.id = id
        self.title = title
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.cancelled = cancelled
        self.doorMethods = doorMethods
        self.doorPrices = doorPrices
        self.ticketing = ticketing
        self.checkinMode = checkinMode
        self.reentryAllowed = reentryAllowed
        self.credentials = credentials
        self.points = points
        self.grants = grants
        self.days = days
        self.sessions = sessions
    }

    /// Los tipos de permiso vigentes, en el orden en que se muestran.
    public func permissions(at date: Date) -> [StaffPermission] {
        StaffPermission.known.filter { permission in grants.contains { $0.permission == permission && $0.isActive(at: date) } }
    }
}
