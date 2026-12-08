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

    public init(id: String, permission: StaffPermission, dayId: String?, sessionId: String?, expiresAt: Date?, grantedBy: String) {
        self.id = id
        self.permission = permission
        self.dayId = dayId
        self.sessionId = sessionId
        self.expiresAt = expiresAt
        self.grantedBy = grantedBy
    }

    /// Para todo el evento: sin día ni función.
    public var isEventWide: Bool { dayId == nil && sessionId == nil }

    /// Sigue vigente a esa hora (la API ya no da los vencidos, pero uno puede vencer con la app abierta).
    public func isActive(at date: Date) -> Bool {
        expiresAt.map { $0 > date } ?? true
    }
}

/// Un evento donde tengo permisos (`staffMe.events`).
public struct StaffEvent: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: LocalizedText
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let grants: [StaffGrant]

    public init(id: String, title: LocalizedText, startsOn: CalendarDay, endsOn: CalendarDay, grants: [StaffGrant]) {
        self.id = id
        self.title = title
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.grants = grants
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
        self.createdAt = createdAt
        self.decidedAt = decidedAt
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

    public init(personId: String, name: String, events: [StaffEvent], accessRequests: [StaffAccessRequest], ticketKeys: [TicketKey]) {
        self.personId = personId
        self.name = name
        self.events = events
        self.accessRequests = accessRequests
        self.ticketKeys = ticketKeys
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
    /// Las funciones de esa fecha dentro de mi alcance.
    public let sessions: [StaffSession]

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
        sessions: [StaffSession]
    ) {
        self.id = id
        self.title = title
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.cancelled = cancelled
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
