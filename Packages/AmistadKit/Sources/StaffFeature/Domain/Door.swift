import AmistadCore
import Foundation

// La puerta: qué decide el teléfono al escanear un código o al marcar a alguien a mano, sin esperar a la red.
//
// Las reglas son una copia de las del servidor (`modules/staff/staff-checkins.service.ts`), en su mismo orden, con
// lo que el teléfono sabe: la lista guardada, las reglas del evento, mis permisos y lo que este teléfono ya marcó. El
// servidor tiene la última palabra: lo que conteste distinto se corrige en la lista y queda a la vista en el
// historial del turno. Las diferencias que no se pueden evitar están en `docs/ARQUITECTURA.md` («Cómo quedó el paso
// 7b»).

/// Las reglas de entrada de un evento, como las da `staffAssignments` en cada día del evento, guardadas para escanear
/// sin red.
public struct DoorRules: Hashable, Sendable {
    public let eventId: String
    public let startsOn: CalendarDay
    public let endsOn: CalendarDay
    public let checkinMode: CheckinMode
    public let reentryAllowed: Bool
    /// Lo que se entrega en la primera llegada (la API lo anota sola al registrar la entrada).
    public let credentials: [CredentialKind]
    /// Puntos de entrada o mesas.
    public let points: [String]
    /// Los días del evento dentro de mi alcance.
    public let days: [StaffDay]
    /// Las funciones del evento dentro de mi alcance.
    public let sessions: [StaffSession]

    public init(
        eventId: String,
        startsOn: CalendarDay,
        endsOn: CalendarDay,
        checkinMode: CheckinMode,
        reentryAllowed: Bool,
        credentials: [CredentialKind],
        points: [String],
        days: [StaffDay],
        sessions: [StaffSession]
    ) {
        self.eventId = eventId
        self.startsOn = startsOn
        self.endsOn = endsOn
        self.checkinMode = checkinMode
        self.reentryAllowed = reentryAllowed
        self.credentials = credentials
        self.points = points
        self.days = days
        self.sessions = sessions
    }

    /// Las reglas de un evento juntando lo que dio `staffAssignments` en cada uno de sus días. `nil` si ninguno lo
    /// trae.
    public init?(eventId: String, assignments: [StaffAssignment]) {
        let mine = assignments.filter { $0.id == eventId }
        guard let last = mine.last else { return nil }
        var days: [StaffDay] = []
        var sessions: [StaffSession] = []
        for assignment in mine {
            days += assignment.days.filter { day in !days.contains { $0.id == day.id } }
            sessions += assignment.sessions.filter { session in !sessions.contains { $0.id == session.id } }
        }
        self.init(
            eventId: eventId,
            startsOn: last.startsOn,
            endsOn: last.endsOn,
            checkinMode: last.checkinMode,
            reentryAllowed: last.reentryAllowed,
            credentials: last.credentials,
            points: last.points,
            days: days.sorted { $0.date < $1.date },
            sessions: sessions.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
        )
    }

    /// Cuántos días se piden las reglas (`staffAssignments` es por fecha).
    public static let windowDays = 14

    /// Las fechas cuyas reglas se piden: de ayer a hoy + 12 (14 días, la fecha de la iglesia), dentro del evento, dure
    /// lo que dure. Ayer, para decir bien «es de ayer» y para seguir en una función que empezó antes de la medianoche.
    /// Con red se vuelven a pedir, así el teléfono puede escanear sin red cualquier día hasta 12 días después de la
    /// última vez que tuvo señal. Antes del evento, sus primeros días; si ya terminó, los últimos.
    public static func window(startsOn: CalendarDay, endsOn: CalendarDay, today: CalendarDay, days count: Int = windowDays) -> [CalendarDay] {
        guard startsOn <= endsOn, let end = endsOn.date else { return [startsOn] }
        let calendar = ChurchTime.calendar
        let yesterday = today.date.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) }.map(CalendarDay.init) ?? today
        var first = max(startsOn, min(yesterday, endsOn))
        if today > endsOn, let back = calendar.date(byAdding: .day, value: -(count - 1), to: end) {
            first = max(startsOn, CalendarDay(back))
        }
        var days: [CalendarDay] = []
        var date = first.date
        while let current = date, days.count < count, CalendarDay(current) <= endsOn {
            days.append(CalendarDay(current))
            date = calendar.date(byAdding: .day, value: 1, to: current)
        }
        return days
    }

    public func session(_ id: String) -> StaffSession? {
        sessions.first { $0.id == id }
    }

    /// El día del evento de esa hora, en la fecha de la iglesia (como `dateInZone` en la API).
    public func day(at date: Date) -> StaffDay? {
        let today = CalendarDay(date)
        return days.first { $0.date == today }
    }

    /// Hasta cuándo se puede escanear en una función: 2 h después de que termina o, si no se sabe cuándo termina, 6 h
    /// después de que empieza.
    public static func closing(of session: StaffSession) -> Date {
        session.endsAt.map { $0.addingTimeInterval(2 * 3_600) } ?? session.startsAt.addingTimeInterval(6 * 3_600)
    }

    /// Las funciones en que se puede escanear a esa hora, sin las canceladas: las de la fecha (por su día o por la fecha
    /// en que empiezan) y las que empezaron antes y siguen (una de ayer que pasa de la medianoche).
    public func sessions(on date: Date) -> [StaffSession] {
        let today = CalendarDay(date)
        let day = self.day(at: date)
        return sessions.filter { session in
            !session.cancelled && (
                CalendarDay(session.startsAt) == today || (day != nil && session.dayId == day?.id)
                    || (session.startsAt <= date && date <= Self.closing(of: session))
            )
        }
    }
}

/// Dónde estoy escaneando: lo que se elige al empezar el turno y queda a la vista. Con función, el turno es de esa
/// función y sirve mientras no termine (`DoorRules.closing(of:)`), aunque cambie la fecha; sin función, es de una fecha
/// de la iglesia: con otra fecha se vuelve a elegir.
public struct ScanShift: Hashable, Sendable {
    /// El punto de entrada o mesa; `nil` si el evento no tiene.
    public let point: String?
    /// La función donde escaneo. Obligatoria con una entrada por función; en los demás modos, solo si mis permisos son
    /// de funciones (la API la necesita para saber que me toca).
    public let sessionId: String?
    /// La fecha de la iglesia en que se eligió; `nil` si no se sabe (entonces, sin función, no sirve para escanear).
    public let day: CalendarDay?

    public init(point: String?, sessionId: String?, day: CalendarDay? = nil) {
        self.point = point
        self.sessionId = sessionId
        self.day = day
    }

    /// Si el turno necesita elegir función: con una entrada por función, o si ninguno de mis permisos de Entrada es
    /// de todo el evento o de un día.
    public static func needsSession(_ rules: DoorRules, grants: [StaffGrant]) -> Bool {
        rules.checkinMode == .perSession || (!grants.isEmpty && grants.allSatisfy { $0.sessionId != nil })
    }
}

/// Dónde cuenta una entrada, según el modo del evento: la función (una por función), el día (una por día) o nada
/// (una sola en el evento). Es lo que la API guarda con la entrada y con lo que busca si ya entró.
public struct CheckinTarget: Hashable, Sendable {
    public let sessionId: String?
    public let dayId: String?

    public init(sessionId: String?, dayId: String?) {
        self.sessionId = sessionId
        self.dayId = dayId
    }
}

/// Una entrada que el teléfono sabe que ya existe: de la lista guardada o marcada en este teléfono.
public struct KnownCheckin: Hashable, Sendable {
    public let attendeeId: String
    public let target: CheckinTarget
    public let scannedAt: Date
    /// Quién la escaneó.
    public let scannedBy: String
    /// La marcó este teléfono (todavía no está en la lista).
    public let isMine: Bool
    /// El modo con que la guardó la API, si lo dijo (`RosterCheckin.mode`).
    public let mode: CheckinMode?

    public init(attendeeId: String, target: CheckinTarget, scannedAt: Date, scannedBy: String, isMine: Bool, mode: CheckinMode? = nil) {
        self.attendeeId = attendeeId
        self.target = target
        self.scannedAt = scannedAt.wholeMilliseconds
        self.scannedBy = scannedBy
        self.isMine = isMine
        self.mode = mode
    }
}

/// Lo que se decide de una persona del registro.
public enum DoorPersonStatus: Hashable, Sendable {
    /// Puede entrar: se registra su entrada. `replacesLater`: ya había una entrada con hora posterior (el reloj de
    /// otro teléfono iba adelantado); la API se queda con la más temprana, la de ahora.
    case canEnter(replacesLater: Bool)
    /// Ya entró (`duplicate`).
    case alreadyIn(at: Date, by: String, here: Bool)
    /// Ya entró y el evento permite reingreso: puede pasar, pero no se registra otra entrada (`reentry`).
    case reentry(at: Date, by: String)
    /// Ya no tiene lugar (se quitó del registro).
    case noPlace
    /// No tiene boleto (a mano, sin pase ni boleto vigente del registro).
    case noTicket
}

/// Una persona del registro y lo que se decidió de ella.
public struct DoorPerson: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let status: DoorPersonStatus
    /// Lo que le toca recibir en su primera llegada (si todavía no se le entregó).
    public let credentials: [CredentialKind]

    public var canEnter: Bool {
        if case .canEnter = status { return true }
        return false
    }
}

/// Lo que dice la puerta.
public enum DoorVerdict: Hashable, Sendable {
    /// Hay personas que pueden entrar (`people` dice quiénes).
    case admit
    /// Nadie más puede entrar: todas las que venían ya entraron. Con reingreso, pueden pasar (`reentry`).
    case alreadyIn
    case reentry
    /// El registro está apartado sin pagar: falta `amountDueCents`.
    case paymentPending(amountDueCents: Int)
    /// Es de otra función, de otro día, de otro evento o fuera de mi permiso (`wrong_session`).
    case wrongPlace(String)
    /// El boleto se anuló, el registro se canceló o venció, o ya nadie tiene lugar (`void`).
    case void(String)
    /// En lista de espera, sin lugar.
    case waitlisted
    /// Nadie de los elegidos tiene boleto (a mano).
    case noTicket
    /// La firma es de la API, pero su huella no está en la lista guardada: no es de este evento (o de mi alcance), o
    /// la lista no está al día.
    case notInRoster
    /// La firma no coincide: no lo hizo la API.
    case forged
    /// Ninguna llave guardada es la suya: no se puede comprobar.
    case unverifiable(keyId: String)
    /// No es un código de Amistad.
    case malformed
}

/// Lo que decidió la puerta con un código o con unas personas elegidas a mano.
public struct DoorDecision: Hashable, Sendable {
    public let verdict: DoorVerdict
    /// El registro, si se encontró.
    public let registration: RosterRegistration?
    /// El código escaneado (para subirlo); `nil` a mano.
    public let ticketCode: String?
    /// El boleto o pase que se escaneó.
    public let ticket: RosterTicket?
    /// Cada persona que venía (las del pase, las activas del boleto o las elegidas a mano), con lo que se decidió.
    public let people: [DoorPerson]
    /// Dónde cuenta la entrada (por el modo del evento y la hora del escaneo).
    public let target: CheckinTarget?
    public let scannedAt: Date

    /// Las que pueden entrar ahora (solo si la puerta dice que pasan).
    public var admissible: [DoorPerson] { verdict == .admit ? people.filter(\.canEnter) : [] }
}

/// La puerta de un evento en un momento: las reglas, el turno, mis permisos de Entrada vigentes, la lista guardada y
/// lo que ya se sabe que entró. Decide sin red; no guarda nada.
public struct Door: Sendable {
    public let rules: DoorRules
    public let shift: ScanShift
    /// Mis permisos de Entrada vigentes en el evento.
    public let grants: [StaffGrant]
    public let roster: StoredRoster
    /// Las entradas que el teléfono sabe que existen: las de la lista y las que marcó este teléfono.
    public private(set) var known: [KnownCheckin]

    public init(rules: DoorRules, shift: ScanShift, grants: [StaffGrant], roster: StoredRoster, marked: [KnownCheckin]) {
        self.rules = rules
        self.shift = shift
        self.grants = grants
        self.roster = roster
        known = roster.registrations.flatMap { registration in
            registration.checkins.map {
                KnownCheckin(
                    attendeeId: $0.attendeeId, target: CheckinTarget(sessionId: $0.sessionId, dayId: $0.dayId),
                    scannedAt: $0.scannedAt, scannedBy: $0.scannedBy, isMine: false, mode: $0.mode
                )
            }
        } + marked
    }

    // MARK: - Un código

    /// Un código escaneado, ya revisado (`TicketVerifier.check`), a la hora `scannedAt` del teléfono.
    public func check(_ code: CodeCheck, at scannedAt: Date) -> DoorDecision {
        switch code {
        case .malformed: return decision(.malformed, at: scannedAt)
        case .unknownKey(let keyId): return decision(.unverifiable(keyId: keyId), at: scannedAt)
        case .forged: return decision(.forged, at: scannedAt)
        case .signed(let ticketCode, let codeHash):
            guard let (registration, ticket) = find(codeHash) else {
                // Salió de la lista (`removed`): se sabe por qué.
                if let removal = roster.removal(of: codeHash), let verdict = Self.verdict(removal.reason) {
                    return decision(verdict, code: ticketCode.text, at: scannedAt)
                }
                return decision(.notInRoster, code: ticketCode.text, at: scannedAt)
            }
            // Como la API: un pase es de su dueño; un boleto por registro, de todas las personas activas.
            let attendees: [RosterAttendee]
            if ticket.kind == .pass {
                attendees = registration.attendees.filter { $0.id == ticket.attendeeId }
            } else {
                attendees = registration.attendees.filter(\.isActive)
            }
            if attendees.isEmpty {
                return decision(.void("Nadie en este registro tiene lugar."), registration: registration, code: ticketCode.text, ticket: ticket, at: scannedAt)
            }
            return group(registration, ticket: ticket, attendees: attendees, code: ticketCode.text, at: scannedAt)
        }
    }

    // MARK: - A mano

    /// Las personas elegidas de un registro (desde la búsqueda), sin código. El registro puede venir más nuevo que la
    /// lista (la búsqueda en el servidor): las entradas que trae también cuentan.
    public func check(_ registration: RosterRegistration, attendeeIds: [String], at scannedAt: Date) -> DoorDecision {
        let attendees = registration.attendees.filter { attendeeIds.contains($0.id) }
        guard !attendees.isEmpty else {
            return decision(.void("Nadie en este registro tiene lugar."), registration: registration, at: scannedAt)
        }
        let listed = Set(roster.registrations.first { $0.id == registration.id }?.checkins.map(\.id) ?? [])
        var door = self
        door.known += registration.checkins.filter { !listed.contains($0.id) }.map {
            KnownCheckin(
                attendeeId: $0.attendeeId, target: CheckinTarget(sessionId: $0.sessionId, dayId: $0.dayId),
                scannedAt: $0.scannedAt, scannedBy: $0.scannedBy, isMine: false, mode: $0.mode
            )
        }
        return door.group(registration, ticket: nil, attendees: attendees, code: nil, at: scannedAt)
    }

    // MARK: - Las reglas

    /// Lo que dice la puerta de un boleto cuyo registro salió de la lista, por el motivo que dio la API. `nil` con un
    /// motivo que esta versión no conoce (se queda «no está en la lista»).
    static func verdict(_ reason: RosterRemoval.Reason) -> DoorVerdict? {
        switch reason {
        case .cancelled: .void("Este registro se canceló.")
        case .expired: .void("Este registro venció sin pagarse.")
        case .outOfScope: .wrongPlace("Este registro se cambió a una función que no te toca.")
        case .unknown: nil
        }
    }

    /// El boleto con esa huella y su registro.
    private func find(_ codeHash: String) -> (RosterRegistration, RosterTicket)? {
        for registration in roster.registrations {
            if let ticket = registration.tickets.first(where: { $0.codeHash == codeHash }) {
                return (registration, ticket)
            }
        }
        return nil
    }

    /// Las personas de un registro en un escaneo, en el orden de la API (`processGroup`): primero dónde cuenta y si
    /// me toca, luego el registro, el boleto y el pago, y al final cada persona.
    private func group(
        _ registration: RosterRegistration,
        ticket: RosterTicket?,
        attendees: [RosterAttendee],
        code: String?,
        at scannedAt: Date
    ) -> DoorDecision {
        let place = target(for: registration, at: scannedAt)
        let blocked: DoorVerdict?
        switch place {
        case .failure(let message):
            blocked = .wrongPlace(message.text)
        case .success(let found):
            if !allowed(found.scope) {
                blocked = .wrongPlace("Tu permiso es para otra función o día.")
            } else if registration.status == .cancelled {
                blocked = .void("Registro cancelado.")
            } else if registration.status == .expired {
                blocked = .void("El registro venció.")
            } else if let ticket, ticket.status != .active {
                blocked = .void("Boleto anulado.")
            } else if registration.status == .pendingPayment {
                blocked = .paymentPending(amountDueCents: registration.amountDueCents)
            } else if registration.status != .confirmed {
                blocked = .waitlisted
            } else {
                blocked = nil
            }
        }
        let target = try? place.get().target
        let people = attendees.map { person(registration, $0, ticket: ticket, target: target, at: scannedAt) }
        let verdict: DoorVerdict
        if let blocked {
            verdict = blocked
        } else if people.contains(where: \.canEnter) {
            verdict = .admit
        } else if people.contains(where: { if case .reentry = $0.status { return true } else { return false } }) {
            verdict = .reentry
        } else if people.contains(where: { if case .alreadyIn = $0.status { return true } else { return false } }) {
            verdict = .alreadyIn
        } else if people.allSatisfy({ $0.status == .noTicket }) {
            verdict = .noTicket
        } else {
            verdict = .void("Esa persona ya no tiene lugar.")
        }
        return DoorDecision(
            verdict: verdict, registration: registration, ticketCode: code, ticket: ticket, people: people,
            target: target, scannedAt: scannedAt.wholeMilliseconds
        )
    }

    /// Una persona (`checkIn` en la API): sin lugar, sin boleto, si ya entró (y si hay reingreso) o si puede entrar.
    private func person(
        _ registration: RosterRegistration,
        _ attendee: RosterAttendee,
        ticket: RosterTicket?,
        target: CheckinTarget?,
        at scannedAt: Date
    ) -> DoorPerson {
        let name = attendee.name.isEmpty ? "Sin nombre" : attendee.name
        // La API anota las credenciales al registrar una entrada, menos las que ya se le entregaron. Las de una
        // entrada que marcó este teléfono todavía no están en la lista: ya se entregaron.
        let delivered = Set(registration.credentials.filter { $0.attendeeId == attendee.id }.map(\.kind))
        let handedHere = known.contains { $0.attendeeId == attendee.id && $0.isMine }
        let credentials = handedHere ? [] : rules.credentials.filter { !delivered.contains($0) }
        func make(_ status: DoorPersonStatus) -> DoorPerson {
            if case .canEnter = status {
                return DoorPerson(id: attendee.id, name: name, status: status, credentials: credentials)
            }
            return DoorPerson(id: attendee.id, name: name, status: status, credentials: [])
        }
        guard attendee.isActive else { return make(.noPlace) }
        if ticket == nil, !hasTicket(registration) { return make(.noTicket) }
        guard let target else { return make(.canEnter(replacesLater: false)) }
        let existing = known.filter { $0.attendeeId == attendee.id && counts($0, for: target) }
            .min { $0.scannedAt < $1.scannedAt }
        guard let existing else { return make(.canEnter(replacesLater: false)) }
        if existing.scannedAt <= scannedAt.wholeMilliseconds {
            return rules.reentryAllowed
                ? make(.reentry(at: existing.scannedAt, by: existing.scannedBy))
                : make(.alreadyIn(at: existing.scannedAt, by: existing.scannedBy, here: existing.isMine))
        }
        // Una entrada guardada con hora posterior a esta: la API se queda con la más temprana.
        return make(.canEnter(replacesLater: true))
    }

    /// Una entrada ya registrada cuenta para la de ahora: la misma función (una por función), el mismo día (una por
    /// día) o cualquiera del evento (una sola). Con el modo con que la guardó la API (`mode`, desde el 9a), como la API:
    /// solo las del modo del evento (`c.mode`), y en ese modo su función, su día o cualquiera. Sin él (lo guardado
    /// antes, lo marcado aquí) se deduce de lo que trae (función, día o nada), como la API guarda cada modo.
    private func counts(_ existing: KnownCheckin, for target: CheckinTarget) -> Bool {
        let place = existing.target
        if let mode = existing.mode, mode != .unknown {
            guard mode == rules.checkinMode else { return false }
            switch mode {
            case .perSession: return place.sessionId != nil && place.sessionId == target.sessionId
            case .perDay: return place.dayId != nil && place.dayId == target.dayId
            case .singleUse, .unknown: return true
            }
        }
        switch rules.checkinMode {
        case .perSession: return place.sessionId != nil && place.sessionId == target.sessionId
        case .perDay: return place.dayId != nil && place.dayId == target.dayId
        case .singleUse, .unknown: return place.sessionId == nil && place.dayId == nil
        }
    }

    /// A mano, la persona entra con su pase, el boleto del registro o algún pase del registro (`ticketFor`).
    private func hasTicket(_ registration: RosterRegistration) -> Bool {
        registration.tickets.contains { $0.status == .active }
    }

    private struct Place {
        let target: CheckinTarget
        /// La función y el día que mi permiso debe alcanzar.
        let scope: (sessionId: String?, dayId: String?)
    }

    private struct Message: Error {
        let text: String
        init(_ text: String) { self.text = text }
    }

    /// Dónde cuenta el escaneo según el modo, y qué debe alcanzar mi permiso (`target` en la API).
    private func target(for registration: RosterRegistration, at scannedAt: Date) -> Result<Place, Message> {
        let regSession = registration.sessionId
        if let chosen = shift.sessionId, rules.session(chosen) == nil {
            return .failure(Message("Esa función no es de este evento."))
        }
        if let chosen = shift.sessionId, let regSession, chosen != regSession {
            return .failure(Message("El boleto es de otra función."))
        }
        // Las reglas traen las funciones de ayer a dentro de 12 días dentro de mi alcance: una que no conozco no es de
        // hoy (ni me toca). Nunca pasa: no se sabe su día ni si se canceló.
        if let regSession, rules.session(regSession) == nil {
            return .failure(Message("El boleto es de otro día o función."))
        }
        let scanDay = rules.day(at: scannedAt)
        switch rules.checkinMode {
        case .perSession:
            guard let sessionId = regSession ?? shift.sessionId else {
                return .failure(Message("Elige la función donde escaneas."))
            }
            let session = rules.session(sessionId)
            if session?.cancelled == true { return .failure(Message("Esa función se canceló.")) }
            return .success(Place(target: CheckinTarget(sessionId: sessionId, dayId: nil), scope: (sessionId, session?.dayId)))
        case .perDay:
            guard let day = scanDay else { return .failure(Message("Hoy no es día del evento.")) }
            if let regDay = regSession.flatMap({ rules.session($0)?.dayId }), regDay != day.id {
                return .failure(Message("El boleto es de otro día."))
            }
            return .success(Place(target: CheckinTarget(sessionId: nil, dayId: day.id), scope: (regSession ?? shift.sessionId, day.id)))
        case .singleUse, .unknown:
            let sessionId = regSession ?? shift.sessionId
            let sessionDay = sessionId.flatMap { rules.session($0)?.dayId }
            return .success(Place(target: CheckinTarget(sessionId: nil, dayId: nil), scope: (sessionId, sessionDay ?? scanDay?.id)))
        }
    }

    /// Mi permiso alcanza ese lugar (`canStaff` en la API): uno de todo el evento, el de esa función o el de ese día.
    private func allowed(_ scope: (sessionId: String?, dayId: String?)) -> Bool {
        grants.contains { grant in
            if grant.isEventWide { return true }
            if let sessionId = grant.sessionId { return sessionId == scope.sessionId }
            return grant.dayId == scope.dayId
        }
    }

    private func decision(
        _ verdict: DoorVerdict,
        registration: RosterRegistration? = nil,
        code: String? = nil,
        ticket: RosterTicket? = nil,
        at scannedAt: Date
    ) -> DoorDecision {
        DoorDecision(
            verdict: verdict, registration: registration, ticketCode: code, ticket: ticket, people: [],
            target: nil, scannedAt: scannedAt.wholeMilliseconds
        )
    }
}
