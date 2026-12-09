import AmistadCore
import Foundation

// La lista de asistentes de un evento, como la da `staffRoster` dentro de mi alcance: nombres, boletos (solo su
// huella), pago, entradas y credenciales. Sin correo ni fechas de nacimiento. Trae nombres y parte del celular de
// otras personas: no se escribe en registros ni en textos de error, y lo guardado no sobrevive a la sesión que lo
// bajó.

/// Cómo está el pago de un registro, para la puerta.
public enum StaffPaymentState: String, Hashable, Sendable {
    case free, paid, pending, refunded, unknown

    public init(apiValue: String) {
        self = StaffPaymentState(rawValue: apiValue) ?? .unknown
    }
}

/// Una persona del registro.
public struct RosterAttendee: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Ocupa un lugar (no si se quitó o se canceló).
    public let isActive: Bool

    public init(id: String, name: String, isActive: Bool) {
        self.id = id
        self.name = name
        self.isActive = isActive
    }
}

/// Un boleto o pase: su huella (SHA-256 del código en base64url), no el código.
public struct RosterTicket: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: TicketKind
    public let status: TicketStatus
    public let codeHash: String
    /// El dueño de un pase; `nil` en un boleto por registro.
    public let attendeeId: String?

    public init(id: String, kind: TicketKind, status: TicketStatus, codeHash: String, attendeeId: String?) {
        self.id = id
        self.kind = kind
        self.status = status
        self.codeHash = codeHash
        self.attendeeId = attendeeId
    }
}

/// Una entrada ya registrada.
public struct RosterCheckin: Identifiable, Hashable, Sendable {
    public let id: String
    public let attendeeId: String
    public let sessionId: String?
    public let dayId: String?
    public let point: String?
    /// La hora del teléfono que escaneó.
    public let scannedAt: Date
    /// Quién escaneó.
    public let scannedBy: String
    /// Con qué modo de entrada se guardó (el del evento en ese momento): si cuenta por función, por día o una vez en
    /// todo el evento. `nil` en lo que se guardó antes de que la API lo diera (y en lo que marcó este teléfono).
    public let mode: CheckinMode?

    public init(
        id: String,
        attendeeId: String,
        sessionId: String?,
        dayId: String?,
        point: String?,
        scannedAt: Date,
        scannedBy: String,
        mode: CheckinMode? = nil
    ) {
        self.id = id
        self.attendeeId = attendeeId
        self.sessionId = sessionId
        self.dayId = dayId
        self.point = point
        self.scannedAt = scannedAt.wholeMilliseconds
        self.scannedBy = scannedBy
        self.mode = mode
    }
}

/// Un gafete, pulsera o kit entregado.
public struct RosterCredential: Hashable, Sendable {
    public let attendeeId: String
    public let kind: CredentialKind
    public let deliveredAt: Date

    public init(attendeeId: String, kind: CredentialKind, deliveredAt: Date) {
        self.attendeeId = attendeeId
        self.kind = kind
        self.deliveredAt = deliveredAt.wholeMilliseconds
    }
}

/// Un registro de la lista.
public struct RosterRegistration: Identifiable, Hashable, Sendable {
    public let id: String
    public let status: RegistrationStatus
    /// La función del registro; `nil` si es para todo el evento.
    public let sessionId: String?
    /// A nombre de quién (quien registró, o el invitado).
    public let contactName: String
    /// Los últimos 4 dígitos del celular de contacto, para buscar sin red.
    public let phoneLast4: String?
    public let paymentState: StaffPaymentState
    /// Lo que falta pagar, en centavos.
    public let amountDueCents: Int
    public let attendees: [RosterAttendee]
    public let tickets: [RosterTicket]
    public let checkins: [RosterCheckin]
    public let credentials: [RosterCredential]

    public init(
        id: String,
        status: RegistrationStatus,
        sessionId: String?,
        contactName: String,
        phoneLast4: String?,
        paymentState: StaffPaymentState,
        amountDueCents: Int,
        attendees: [RosterAttendee],
        tickets: [RosterTicket],
        checkins: [RosterCheckin],
        credentials: [RosterCredential]
    ) {
        self.id = id
        self.status = status
        self.sessionId = sessionId
        self.contactName = contactName
        self.phoneLast4 = phoneLast4
        self.paymentState = paymentState
        self.amountDueCents = amountDueCents
        self.attendees = attendees
        self.tickets = tickets
        self.checkins = checkins
        self.credentials = credentials
    }

    /// Ya no tiene lugar: en una actualización, `cancelled` y `expired` quieren decir quitarlo de la lista. La API no
    /// manda los de lista de espera (`staffRoster` los deja fuera, con y sin `since`); si llegara uno, tampoco ocupa
    /// lugar.
    public var isGone: Bool {
        Self.isGone(status)
    }

    /// Un registro con este estado ya no tiene lugar.
    static func isGone(_ status: RegistrationStatus) -> Bool {
        status == .cancelled || status == .expired || status == .waitlisted
    }
}

/// Una página de `staffRoster`.
public struct RosterPage: Sendable {
    public let registrations: [RosterRegistration]
    public let endCursor: String?
    public let hasNextPage: Bool
    /// La hora del servidor para el siguiente `since` (con margen hacia atrás: puede repetir registros).
    public let serverTime: Date
    /// Cuántos registros trae la lista completa (o la actualización), en todas sus páginas: cuánto falta por bajar.
    public let totalCount: Int?

    public init(registrations: [RosterRegistration], endCursor: String?, hasNextPage: Bool, serverTime: Date, totalCount: Int? = nil) {
        self.registrations = registrations
        self.endCursor = endCursor
        self.hasNextPage = hasNextPage
        self.serverTime = serverTime
        self.totalCount = totalCount
    }
}

/// La lista de un evento guardada en el teléfono: completa, de una cuenta y con desde cuándo pedir cambios.
public struct StoredRoster: Hashable, Sendable {
    public let eventId: String
    /// La llave de la cuenta que la bajó (`SessionAccount.accountKey`): solo se entrega a esa cuenta.
    public let owner: String
    /// La huella de mis permisos de Entrada con que se bajó (`StaffEvent.checkinScope`).
    public let scope: String
    /// Los registros vigentes, por id.
    public let registrations: [RosterRegistration]
    /// El `serverTime` de la primera página de la última bajada completa: el `since` de la siguiente.
    public let since: Date
    /// Cuándo terminó la última bajada (la hora del teléfono): «Lista de hace 12 min».
    public let syncedAt: Date
    /// Las llaves para revisar firmas sin red (las usa el paso 7b).
    public let ticketKeys: [TicketKey]

    public init(
        eventId: String,
        owner: String,
        scope: String,
        registrations: [RosterRegistration],
        since: Date,
        syncedAt: Date,
        ticketKeys: [TicketKey]
    ) {
        self.eventId = eventId
        self.owner = owner
        self.scope = scope
        self.registrations = registrations
        self.since = since.wholeMilliseconds
        self.syncedAt = syncedAt.wholeMilliseconds
        self.ticketKeys = ticketKeys
    }

    /// La lista con los cambios que llegaron con `since`: lo que trae se reemplaza, lo cancelado o vencido se quita.
    /// Aplicar los mismos cambios dos veces da lo mismo.
    public func applying(_ changes: [RosterRegistration], since: Date, syncedAt: Date, ticketKeys: [TicketKey]) -> StoredRoster {
        var byId = Dictionary(registrations.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for change in changes {
            byId[change.id] = change.isGone ? nil : change
        }
        return StoredRoster(
            eventId: eventId,
            owner: owner,
            scope: scope,
            registrations: byId.values.sorted { $0.id < $1.id },
            since: since,
            syncedAt: syncedAt,
            ticketKeys: ticketKeys
        )
    }

    /// La lista con entradas y credenciales que la API acaba de contestar (las que subió este teléfono, o las que ya
    /// existían): una entrada con el mismo id se reemplaza (la API se quedó con la más temprana); una credencial que
    /// la persona ya tenía no se repite. Lo demás queda igual, también `since`: la siguiente actualización trae la
    /// verdad del servidor.
    public func recording(checkins: [RosterCheckin], credentials: [RosterCredential]) -> StoredRoster {
        let changed = registrations.map { registration -> RosterRegistration in
            let people = Set(registration.attendees.map(\.id))
            let mine = checkins.filter { people.contains($0.attendeeId) }
            let handed = credentials.filter { people.contains($0.attendeeId) }
            guard !mine.isEmpty || !handed.isEmpty else { return registration }
            var entries = registration.checkins
            for checkin in mine {
                if let index = entries.firstIndex(where: { $0.id == checkin.id }) {
                    entries[index] = checkin
                } else {
                    entries.append(checkin)
                }
            }
            var given = registration.credentials
            for credential in handed where !given.contains(where: { $0.attendeeId == credential.attendeeId && $0.kind == credential.kind }) {
                given.append(credential)
            }
            return RosterRegistration(
                id: registration.id, status: registration.status, sessionId: registration.sessionId,
                contactName: registration.contactName, phoneLast4: registration.phoneLast4,
                paymentState: registration.paymentState, amountDueCents: registration.amountDueCents,
                attendees: registration.attendees, tickets: registration.tickets,
                checkins: entries.sorted { ($0.scannedAt, $0.id) < ($1.scannedAt, $1.id) }, credentials: given
            )
        }
        return StoredRoster(
            eventId: eventId, owner: owner, scope: scope, registrations: changed, since: since, syncedAt: syncedAt,
            ticketKeys: ticketKeys
        )
    }

    /// La lista con un registro agregado (o en lugar del que tenga su id); uno que ya no tiene lugar se quita.
    public func inserting(_ registration: RosterRegistration) -> StoredRoster {
        var byId = Dictionary(registrations.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        byId[registration.id] = registration.isGone ? nil : registration
        return StoredRoster(
            eventId: eventId, owner: owner, scope: scope, registrations: byId.values.sorted { $0.id < $1.id }, since: since,
            syncedAt: syncedAt, ticketKeys: ticketKeys
        )
    }

    /// La lista con lo que contestó un pago en puerta: el registro queda con su estado nuevo y lo que falta (pagado si
    /// ya no falta nada). Si ya no tiene lugar (se canceló después del cobro: la respuesta repetida trae el estado de
    /// hoy), se quita, como al aplicar cambios. Lo demás queda igual.
    public func paying(_ payment: PaymentRecorded) -> StoredRoster {
        let changed = registrations.compactMap { registration -> RosterRegistration? in
            guard registration.id == payment.registrationId else { return registration }
            guard !RosterRegistration.isGone(payment.status) else { return nil }
            return RosterRegistration(
                id: registration.id, status: payment.status, sessionId: registration.sessionId,
                contactName: registration.contactName, phoneLast4: registration.phoneLast4,
                paymentState: payment.balanceDueCents == 0 ? .paid : .pending, amountDueCents: payment.balanceDueCents,
                attendees: registration.attendees, tickets: registration.tickets, checkins: registration.checkins,
                credentials: registration.credentials
            )
        }
        return StoredRoster(
            eventId: eventId, owner: owner, scope: scope, registrations: changed, since: since, syncedAt: syncedAt,
            ticketKeys: ticketKeys
        )
    }

    /// Cuántas personas con lugar hay.
    public var activePeople: Int {
        registrations.reduce(0) { $0 + $1.attendees.filter(\.isActive).count }
    }
}

/// Donde se guarda la lista de cada evento. No sabe de sesiones ni de permisos: qué se guarda, a quién se entrega y
/// cuándo se borra lo decide `OfflineRosters`.
public protocol RosterStore: Sendable {
    /// La lista de un evento; `nil` si no hay, no se entiende (y entonces la quita) o está marcada para borrar.
    func load(eventId: String) async -> StoredRoster?
    /// La guarda de una vez (escritura atómica): una escritura que se corta deja la anterior. `false` si no se pudo.
    /// Guardarla quita la marca de borrar: lo de antes ya no está.
    func save(_ roster: StoredRoster) async -> Bool
    /// `true` si ya no queda nada que leer de ese evento. Si no se pudo, queda **marcada para borrar**: no se vuelve
    /// a entregar (tampoco después de reiniciar la app) y `retryRemovals()` lo vuelve a intentar.
    func remove(eventId: String) async -> Bool
    /// Los eventos con lista guardada (también los marcados para borrar).
    func eventIds() async -> [String]
    /// Vuelve a intentar los borrados que fallaron. `true` si ya no queda ninguno.
    func retryRemovals() async -> Bool
}

/// Dónde se anota que cambió lo guardado de un evento (se guardó o se borró la lista), como `RegistrationChanges`.
/// La implementación que la presentación observa es `RosterLog`.
@MainActor
public protocol RosterChanges: AnyObject {
    /// Cambia cada vez que cambia lo guardado del evento.
    func version(of eventId: String) -> Int
    func record(_ eventId: String)
}

extension Date {
    /// La misma hora en milisegundos enteros, como se guarda en el archivo: lo que se lee es idéntico a lo guardado.
    var wholeMilliseconds: Date {
        Date(timeIntervalSince1970: Double(millisecondsSince1970) / 1000)
    }

    /// Milisegundos desde 1970, redondeados.
    var millisecondsSince1970: Int64 {
        Int64((timeIntervalSince1970 * 1000).rounded())
    }
}
