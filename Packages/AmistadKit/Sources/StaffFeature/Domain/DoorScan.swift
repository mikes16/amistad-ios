import AmistadCore
import Foundation

/// Una entrada marcada en este teléfono (escaneada o a mano): lo que se sube a la API (`staffSubmitCheckins`) y lo que
/// se ve en el historial del turno. Se escribe en el teléfono antes de mostrar «pasa».
public struct DoorScan: Identifiable, Hashable, Sendable {
    /// Una persona que entró con este escaneo.
    public struct Person: Hashable, Sendable {
        public let id: String
        public let name: String
        /// Lo que se le entregó en su primera llegada (la API lo anota sola).
        public let credentials: [CredentialKind]

        public init(id: String, name: String, credentials: [CredentialKind]) {
            self.id = id
            self.name = name
            self.credentials = credentials
        }
    }

    /// El `clientId`: un UUID que hace el teléfono. Reenviarlo no guarda nada nuevo en la API y contesta lo mismo.
    public let id: String
    public let eventId: String
    /// El código escaneado; `nil` si se marcó a mano.
    public let ticketCode: String?
    /// Quiénes entran (las elegidas; con un pase, su dueño).
    public let people: [Person]
    /// La hora del teléfono, tal cual (no la «hora que cuenta» de los permisos).
    public let scannedAt: Date
    public let point: String?
    /// La función del turno.
    public let sessionId: String?
    /// El día del evento de `scannedAt`, en la fecha de la iglesia.
    public let dayId: String?
    /// No había red al escanear.
    public let offline: Bool
    /// Para el historial: el registro y a nombre de quién.
    public let registrationId: String
    public let contactName: String
    /// Dónde cuenta la entrada (por el modo del evento): con esto se sabe sin red que ya entró.
    public let target: CheckinTarget
    /// Quién escaneó (mi nombre), para la lista guardada.
    public let scannedBy: String
    /// Lo que contestó la API; `nil` mientras está pendiente.
    public let answer: ScanAnswer?

    public init(
        id: String,
        eventId: String,
        ticketCode: String?,
        people: [Person],
        scannedAt: Date,
        point: String?,
        sessionId: String?,
        dayId: String?,
        offline: Bool,
        registrationId: String,
        contactName: String,
        target: CheckinTarget,
        scannedBy: String,
        answer: ScanAnswer? = nil
    ) {
        self.id = id
        self.eventId = eventId
        self.ticketCode = ticketCode
        self.people = people
        self.scannedAt = scannedAt.wholeMilliseconds
        self.point = point
        self.sessionId = sessionId
        self.dayId = dayId
        self.offline = offline
        self.registrationId = registrationId
        self.contactName = contactName
        self.target = target
        self.scannedBy = scannedBy
        self.answer = answer
    }

    public var attendeeIds: [String] { people.map(\.id) }

    public var isPending: Bool { answer == nil }

    /// La misma entrada con la respuesta de la API.
    public func answered(_ answer: ScanAnswer) -> DoorScan {
        DoorScan(
            id: id, eventId: eventId, ticketCode: ticketCode, people: people, scannedAt: scannedAt, point: point,
            sessionId: sessionId, dayId: dayId, offline: offline, registrationId: registrationId,
            contactName: contactName, target: target, scannedBy: scannedBy, answer: answer
        )
    }

    /// Las personas cuya entrada cuenta: todas mientras está pendiente; con respuesta, las que la API registró.
    public var counted: [Person] {
        switch answer {
        case nil: return people
        case .refused: return []
        case .answered(let outcomes):
            let accepted = Set(outcomes.filter { $0.result == .accepted }.compactMap(\.attendeeId))
            return people.filter { accepted.contains($0.id) }
        }
    }
}

/// Lo que contestó la API a una entrada.
public enum ScanAnswer: Hashable, Sendable {
    /// Un resultado por persona.
    case answered([CheckinOutcome])
    /// La API rechazó el lote entero (sin permiso, datos que no acepta): la entrada no se registró. El motivo es para
    /// mostrarlo.
    case refused(String)
}

/// El resultado de una persona en un escaneo (`StaffCheckinOutcome`).
public struct CheckinOutcome: Hashable, Sendable {
    public enum Result: String, Hashable, Sendable {
        case accepted, duplicate, reentry, void, unknown
        case wrongSession = "wrong_session"
        case paymentPending = "payment_pending"
        case other

        public init(apiValue: String) {
            self = Result(rawValue: apiValue) ?? .other
        }
    }

    public let clientId: String
    /// `nil` cuando el escaneo no llegó a una persona (código desconocido).
    public let attendeeId: String?
    public let result: Result
    /// La entrada guardada (`accepted`) o la que ya existía (`duplicate`, `reentry`).
    public let checkinId: String?
    /// Texto corto de la API para mostrar.
    public let message: String
    /// Con `duplicate` o `reentry`: a qué hora fue la entrada que vale y quién la escaneó.
    public let firstScannedAt: Date?
    public let firstScannedBy: String?
    /// `accepted` de un escaneo más temprano que llegó después: tomó el lugar de una entrada guardada con hora
    /// posterior, de otro teléfono.
    public let replacedLaterScan: Bool
    /// La hora del teléfono estaba fuera de rango y la API usó la suya.
    public let scannedAtAdjusted: Bool

    public init(
        clientId: String,
        attendeeId: String?,
        result: Result,
        checkinId: String?,
        message: String,
        firstScannedAt: Date?,
        firstScannedBy: String?,
        replacedLaterScan: Bool,
        scannedAtAdjusted: Bool
    ) {
        self.clientId = clientId
        self.attendeeId = attendeeId
        self.result = result
        self.checkinId = checkinId
        self.message = message
        self.firstScannedAt = firstScannedAt?.wholeMilliseconds
        self.firstScannedBy = firstScannedBy
        self.replacedLaterScan = replacedLaterScan
        self.scannedAtAdjusted = scannedAtAdjusted
    }
}

/// Un lote que salió y no tuvo respuesta: se vuelve a mandar igual, con la misma llave, hasta que la tenga.
public struct PendingBatch: Hashable, Sendable {
    /// La `Idempotency-Key`.
    public let key: UUID
    /// Las entradas del lote, en orden.
    public let scanIds: [String]

    public init(key: UUID, scanIds: [String]) {
        self.key = key
        self.scanIds = scanIds
    }
}

/// Lo que este teléfono guarda de una cuenta en un evento: las reglas para escanear sin red, el turno y las entradas
/// marcadas (pendientes y con respuesta), con el lote en camino si hay uno.
public struct StoredScans: Hashable, Sendable {
    /// La llave de la cuenta que marcó (`SessionAccount.accountKey`): solo esa cuenta las sube y las ve.
    public let owner: String
    public let eventId: String
    public var rules: DoorRules?
    public var shift: ScanShift?
    /// En el orden en que se marcaron.
    public var scans: [DoorScan]
    public var batch: PendingBatch?

    public init(owner: String, eventId: String, rules: DoorRules? = nil, shift: ScanShift? = nil, scans: [DoorScan] = [], batch: PendingBatch? = nil) {
        self.owner = owner
        self.eventId = eventId
        self.rules = rules
        self.shift = shift
        self.scans = scans
        self.batch = batch
    }

    public var pending: [DoorScan] { scans.filter(\.isPending) }
}

/// De qué cuenta y evento es un archivo de entradas.
public struct ScanFileKey: Hashable, Sendable {
    public let owner: String
    public let eventId: String

    public init(owner: String, eventId: String) {
        self.owner = owner
        self.eventId = eventId
    }
}

/// Donde se guardan las entradas marcadas: un archivo por cuenta y evento. Solo guarda, lee y borra; qué se guarda,
/// a quién se entrega y cuándo se borra lo decide `ScanQueue`.
public protocol ScanStore: Sendable {
    /// `nil` si no hay. Uno que no se entiende no se entrega, pero **no se borra**: puede traer entradas sin subir.
    func load(_ key: ScanFileKey) async -> StoredScans?
    /// De una vez (escritura atómica): una escritura que se corta deja la anterior. `false` si no se pudo.
    func save(_ scans: StoredScans) async -> Bool
    /// `true` si ya no queda nada que leer.
    func remove(_ key: ScanFileKey) async -> Bool
    /// Los archivos que hay.
    func keys() async -> [ScanFileKey]
}

/// Subir entradas a la API (permiso Entrada).
public protocol CheckinRepository: Sendable {
    /// Un lote de hasta 100 entradas de un evento, con su `Idempotency-Key`: la misma llave y el mismo lote contestan
    /// lo mismo sin volver a guardar. Un resultado por persona, en el orden del lote.
    ///
    /// - Parameter deviceId: este teléfono (el `installationId` con que se registró); la API lo ignora si no es de mi
    ///   cuenta.
    func submitCheckins(eventId: String, deviceId: String?, scans: [DoorScan], idempotencyKey: UUID) async throws -> [CheckinOutcome]
}
