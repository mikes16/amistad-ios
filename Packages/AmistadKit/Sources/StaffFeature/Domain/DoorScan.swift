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

    /// El `clientId`: un UUID que hace el teléfono, en minúsculas. Reenviarlo no guarda nada nuevo en la API y contesta
    /// lo mismo.
    public let id: String
    public let eventId: String
    /// El código escaneado, mientras haga falta para subirla. Es una credencial: en cuanto la API contesta, no se
    /// guarda más (ver `answered(_:at:)`). `nil` también si se marcó a mano.
    public let ticketCode: String?
    /// Se marcó a mano (sin código).
    public let byHand: Bool
    /// Quiénes entran (las elegidas; con un pase, su dueño).
    public let people: [Person]
    /// La hora del teléfono, tal cual (no la «hora que cuenta» de los permisos).
    public let scannedAt: Date
    public let point: String?
    /// La función del turno.
    public let sessionId: String?
    /// No había red al escanear.
    public let offline: Bool
    /// Para el historial: el registro y a nombre de quién.
    public let registrationId: String
    public let contactName: String
    /// Dónde cuenta la entrada (por el modo del evento y la hora del escaneo): con esto se sabe sin red que ya entró. El
    /// día no se manda a la API: ella lo saca de la hora (y si la corrige, de la suya).
    public let target: CheckinTarget
    /// Quién escaneó (mi nombre), para la lista guardada.
    public let scannedBy: String
    /// Lo que contestó la API; `nil` mientras está pendiente.
    public let answer: ScanAnswer?
    /// Cuándo contestó (la hora del teléfono): el historial de lo contestado cuenta desde aquí.
    public let answeredAt: Date?
    /// Retenida por desacuerdo: la huella de mi Entrada en el evento cuando la API la retuvo
    /// (`StaffEvent.checkinFingerprint`). Con otra huella se vuelve a mandar sola; con la misma, no.
    public let heldFingerprint: String?

    public init(
        id: String,
        eventId: String,
        ticketCode: String?,
        byHand: Bool? = nil,
        people: [Person],
        scannedAt: Date,
        point: String?,
        sessionId: String?,
        offline: Bool,
        registrationId: String,
        contactName: String,
        target: CheckinTarget,
        scannedBy: String,
        answer: ScanAnswer? = nil,
        answeredAt: Date? = nil,
        heldFingerprint: String? = nil
    ) {
        self.id = id
        self.eventId = eventId
        self.ticketCode = ticketCode
        self.byHand = byHand ?? (ticketCode == nil)
        self.people = people
        self.scannedAt = scannedAt.wholeMilliseconds
        self.point = point
        self.sessionId = sessionId
        self.offline = offline
        self.registrationId = registrationId
        self.contactName = contactName
        self.target = target
        self.scannedBy = scannedBy
        self.answer = answer
        self.answeredAt = answeredAt?.wholeMilliseconds
        self.heldFingerprint = heldFingerprint
    }

    public var attendeeIds: [String] { people.map(\.id) }

    /// Falta subirla (y se sube sola).
    public var isPending: Bool { answer == nil }

    /// La API no la aceptó y quedó retenida: no se registró, no se borra sola y se vuelve a mandar cuando se pueda.
    public var isHeld: Bool {
        if case .held = answer { return true }
        return false
    }

    /// Todavía no la registró la API: pendiente o retenida. Así cuenta en todos los avisos.
    public var isUnsent: Bool { isPending || isHeld }

    /// La misma entrada con la respuesta de la API, a esa hora. Con resultados ya no guarda el código; retenida sí
    /// (hace falta para volver a mandarla).
    ///
    /// - Parameter fingerprint: con un desacuerdo, la huella de mi Entrada en el evento en ese momento.
    public func answered(_ answer: ScanAnswer, at date: Date, fingerprint: String? = nil) -> DoorScan {
        let keepsCode: Bool = if case .held = answer { true } else { false }
        return DoorScan(
            id: id, eventId: eventId, ticketCode: keepsCode ? ticketCode : nil, byHand: byHand, people: people,
            scannedAt: scannedAt, point: point, sessionId: sessionId, offline: offline, registrationId: registrationId,
            contactName: contactName, target: target, scannedBy: scannedBy, answer: answer, answeredAt: date,
            heldFingerprint: fingerprint
        )
    }

    /// Una retenida que se vuelve a mandar: otra vez pendiente.
    public func released() -> DoorScan {
        DoorScan(
            id: id, eventId: eventId, ticketCode: ticketCode, byHand: byHand, people: people, scannedAt: scannedAt,
            point: point, sessionId: sessionId, offline: offline, registrationId: registrationId, contactName: contactName,
            target: target, scannedBy: scannedBy
        )
    }

    /// Las personas cuya entrada cuenta en la puerta: todas mientras no la registra la API (pendiente o retenida: ya
    /// pasaron); con respuesta, las que la API registró, salvo las que registró con su propia hora (el reloj del
    /// teléfono estaba mal: dónde cuenta lo dice la lista al actualizarse, no la hora de aquí).
    public var counted: [Person] {
        switch answer {
        case nil, .held: return people
        case .answered(let outcomes):
            let accepted = Set(outcomes.filter { $0.result == .accepted && !$0.scannedAtAdjusted }.compactMap(\.attendeeId))
            return people.filter { accepted.contains($0.id) }
        }
    }
}

/// Por qué quedó retenida una entrada.
public enum ScanHold: String, Hashable, Sendable {
    /// La API la rechazó por permiso (`permission_denied`): se vuelve a mandar cuando `staffMe` contesta con Entrada
    /// vigente en el evento, o con «Subir ahora».
    case permission
    /// El teléfono la dio por buena y la API contestó `wrong_session` («Tu permiso es para otra función o día», o un
    /// boleto de otra función: no se distinguen). Es un desacuerdo, no una respuesta: se vuelve a mandar como una de
    /// permiso.
    case disagreement
    /// La API no aceptó sus datos (`validation_failed`) o el evento (`not_found`): solo con «Subir ahora».
    case rejected
}

/// Lo que contestó la API a una entrada.
public enum ScanAnswer: Hashable, Sendable {
    /// Un resultado por persona.
    case answered([CheckinOutcome])
    /// La API no la aceptó: queda retenida, con el motivo para mostrarlo. Nunca se borra sola: se vuelve a mandar o se
    /// descarta a mano.
    case held(ScanHold, String)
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

    /// Las que se suben solas.
    public var pending: [DoorScan] { scans.filter(\.isPending) }
    /// Las que la API todavía no registró (pendientes o retenidas).
    public var unsent: [DoorScan] { scans.filter(\.isUnsent) }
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
    /// `nil` si no hay. Uno que no se entiende (cortado, de otra versión, con otro dueño adentro) no se entrega, pero
    /// **no se borra**: puede traer entradas sin subir. Se aparta (`setAside()`). Lo apartado de esa cuenta y evento
    /// que ya se entiende se entrega junto (ver `retrySetAside()`).
    func load(_ key: ScanFileKey) async -> StoredScans?
    /// De una vez (escritura atómica): una escritura que se corta deja la anterior. `false` si no se pudo.
    func save(_ scans: StoredScans) async -> Bool
    /// `true` si ya no queda nada que leer.
    func remove(_ key: ScanFileKey) async -> Bool
    /// Los archivos que hay.
    func keys() async -> [ScanFileKey]
    /// Los archivos apartados porque no se entendían: de qué cuenta y evento (si se sabe) y cuántas entradas sin
    /// respuesta parecen traer (al menos una).
    func setAside() async -> [SetAsideScans]
    /// Vuelve a intentar leer los apartados (al arrancar: una versión nueva de la app puede entenderlos). Los que ya se
    /// entienden se juntan con lo que ocupe su lugar (sin repetir ninguna entrada por su `clientId`) y dejan de estar
    /// apartados. `load` también lo hace, antes de entregar un archivo.
    func retrySetAside() async
    /// Borra los apartados de esa cuenta que siguen sin entenderse (a mano, ya confirmado): antes intenta juntar cada
    /// uno, como al leer. Regresa cuántas entradas parecían traer los que se borraron.
    func discardSetAside(owner: String) async -> Int
}

/// Un archivo de entradas apartado porque no se entendía.
public struct SetAsideScans: Hashable, Sendable {
    /// De qué cuenta y evento, si su nombre lo dice.
    public let key: ScanFileKey?
    /// Cuántas entradas sin respuesta parece traer (al menos una: no se sabe).
    public let entries: Int

    public init(key: ScanFileKey?, entries: Int) {
        self.key = key
        self.entries = entries
    }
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
