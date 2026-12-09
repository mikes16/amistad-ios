import AmistadCore
import Foundation

// Taquilla (permiso Taquilla): vender en puerta a quien llega sin registro y cobrar lo que le falta a un registro.
// Solo con red: cobrar mueve dinero y lugares, así que no hay ventas sin señal ni una cola de cobros. Lo decide todo la
// API (`modules/staff/staff-box-office.service.ts`): precio, lugares, alcance y formas de pago. El dinero va en
// centavos enteros.

/// Una persona que llega a taquilla. La lista guardada no da el `personId` de nadie (sus ids son de las personas del
/// registro), así que siempre se manda el nombre; con nombre y celular iguales a los de una persona que ya existe, la
/// API toma esa persona.
public struct WalkIn: Hashable, Sendable {
    public var name: String
    /// Para el precio de niño; sin ella, precio de adulto.
    public var birthDate: CalendarDay?
    /// Opcional.
    public var phone: String?

    public init(name: String, birthDate: CalendarDay? = nil, phone: String? = nil) {
        self.name = name
        self.birthDate = birthDate
        self.phone = phone
    }
}

/// A quiénes se vende en puerta: el evento, la función (obligatoria si el evento tiene funciones) y las personas.
public struct BoxOfficeRequest: Hashable, Sendable {
    public let eventId: String
    public let sessionId: String?
    public let people: [WalkIn]

    public init(eventId: String, sessionId: String?, people: [WalkIn]) {
        self.eventId = eventId
        self.sessionId = sessionId
        self.people = people
    }
}

/// Lo que costaría en puerta, sin cobrar ni apartar lugar (`staffBoxOfficeQuote`).
public struct BoxOfficeQuote: Hashable, Sendable {
    public struct Line: Hashable, Sendable {
        /// La persona que ya existe (reconocida por nombre y celular); `nil` si es alguien nuevo.
        public let personId: String?
        public let name: String
        /// «Día del evento», «Niños»; `nil` si el evento es sin costo.
        public let priceLabel: LocalizedText?
        public let amountCents: Int

        public init(personId: String?, name: String, priceLabel: LocalizedText?, amountCents: Int) {
            self.personId = personId
            self.name = name
            self.priceLabel = priceLabel
            self.amountCents = amountCents
        }
    }

    public let totalCents: Int
    public let currency: String
    public let lines: [Line]
    /// Las formas de pago en puerta que acepta el evento (efectivo, terminal).
    public let methods: [PaymentMethod]
    /// Lugares que tomaría la venta.
    public let places: Int
    /// Lugares que quedan ahora; `nil` si no hay límite.
    public let placesLeft: Int?

    public init(totalCents: Int, currency: String, lines: [Line], methods: [PaymentMethod], places: Int, placesLeft: Int?) {
        self.totalCents = totalCents
        self.currency = currency
        self.lines = lines
        self.methods = methods
        self.places = places
        self.placesLeft = placesLeft
    }
}

/// Por qué la puerta no vendería, o no vendió: no se cobró ni se guardó nada.
public enum BoxOfficeRefusal: Hashable, Sendable {
    /// Alguien ya tiene lugar en el evento (o en la función).
    case alreadyRegistered(registrationId: String?)
    /// No caben.
    case eventFull
    /// El evento (o la función) ya no vende: cancelado, terminado, sin precio de taquilla…, con el motivo de la API.
    case notOpen(message: String)
    /// Más personas de las que deja el evento por registro.
    case partyTooLarge(maxPartySize: Int)
    /// El evento no acepta esa forma de pago en puerta.
    case paymentMethodNotAllowed(allowed: [PaymentMethod], message: String)
    /// El total ya no es el que se mostró.
    case priceChanged(newTotalCents: Int)
}

public enum BoxOfficeQuoteOutcome: Hashable, Sendable {
    case quote(BoxOfficeQuote)
    case refused(BoxOfficeRefusal)
}

/// Cómo se pagó en puerta: efectivo, o terminal con su folio.
public struct DoorPaymentInput: Hashable, Sendable {
    /// `.cash` o `.terminal`.
    public let method: PaymentMethod
    /// El folio de la terminal (no se puede repetir); `nil` en efectivo.
    public let reference: String?

    public init(method: PaymentMethod, reference: String?) {
        self.method = method
        self.reference = reference
    }
}

/// Un pago en efectivo o terminal que quedó registrado.
public struct DoorPayment: Hashable, Sendable {
    public let id: String
    public let method: PaymentMethod
    public let amountCents: Int
    /// El folio de la terminal, si se dio.
    public let reference: String?
    public let createdAt: Date

    public init(id: String, method: PaymentMethod, amountCents: Int, reference: String?, createdAt: Date) {
        self.id = id
        self.method = method
        self.amountCents = amountCents
        self.reference = reference
        self.createdAt = createdAt
    }
}

/// Un boleto recién vendido: lo de la lista, más su código firmado. El código solo se muestra en la pantalla de la
/// venta; no se guarda (la lista guarda su huella).
public struct SoldTicket: Identifiable, Hashable, Sendable {
    public let id: String
    public let kind: TicketKind
    public let status: TicketStatus
    public let attendeeId: String?
    public let codeHash: String
    public let code: String

    public init(id: String, kind: TicketKind, status: TicketStatus, attendeeId: String?, codeHash: String, code: String) {
        self.id = id
        self.kind = kind
        self.status = status
        self.attendeeId = attendeeId
        self.codeHash = codeHash
        self.code = code
    }
}

/// La venta hecha: registro pagado y confirmado, con sus boletos para dejar pasar de inmediato.
public struct BoxOfficeSale: Hashable, Sendable {
    public let totalCents: Int
    /// `nil` si fue sin costo.
    public let payment: DoorPayment?
    /// El registro nuevo, como viene en la lista: entra a la lista guardada sin bajarla.
    public let registration: RosterRegistration
    public let tickets: [SoldTicket]

    public init(totalCents: Int, payment: DoorPayment?, registration: RosterRegistration, tickets: [SoldTicket]) {
        self.totalCents = totalCents
        self.payment = payment
        self.registration = registration
        self.tickets = tickets
    }
}

public enum BoxOfficeSaleOutcome: Hashable, Sendable {
    case sold(BoxOfficeSale)
    case refused(BoxOfficeRefusal)
}

/// Cobrar lo que le falta a un registro (`staffRecordPayment`).
public struct PaymentRequest: Hashable, Sendable {
    public let eventId: String
    public let registrationId: String
    public let amountCents: Int
    public let payment: DoorPaymentInput

    public init(eventId: String, registrationId: String, amountCents: Int, payment: DoorPaymentInput) {
        self.eventId = eventId
        self.registrationId = registrationId
        self.amountCents = amountCents
        self.payment = payment
    }
}

/// El pago quedó registrado: cómo quedó el registro.
public struct PaymentRecorded: Hashable, Sendable {
    public let registrationId: String
    /// `confirmed` (pagado completo, boletos activos) o `pendingPayment` (falta). Al repetir la llave, el estado de hoy:
    /// `cancelled` si se canceló después del cobro (lo corrige la API: hoy todavía repite el de cuando se cobró).
    public let status: RegistrationStatus
    public let totalCents: Int
    public let amountPaidCents: Int
    public let balanceDueCents: Int
    public let payment: DoorPayment

    public init(
        registrationId: String,
        status: RegistrationStatus,
        totalCents: Int,
        amountPaidCents: Int,
        balanceDueCents: Int,
        payment: DoorPayment
    ) {
        self.registrationId = registrationId
        self.status = status
        self.totalCents = totalCents
        self.amountPaidCents = amountPaidCents
        self.balanceDueCents = balanceDueCents
        self.payment = payment
    }
}

/// Por qué no se aceptó un pago; no se guardó nada.
public struct PaymentRefusal: Hashable, Sendable {
    public enum Reason: String, Hashable, Sendable {
        /// Ya no recibe pagos: cancelado, o su función o su evento (saldo 0), u otro estado que no se cobra (en lista de
        /// espera, con su saldo).
        case notPayable = "not_payable"
        /// Ya está pagado.
        case nothingDue = "nothing_due"
        /// El monto pasa de lo que falta.
        case amountTooLarge = "amount_too_large"
        /// Se paga completo: no tiene fecha límite de pago por delante.
        case partialNotAllowed = "partial_not_allowed"
        /// Venció y ya no hay lugar (o la función ya no vende) para reactivarlo.
        case noRoom = "no_room"
        case unknown

        public init(apiValue: String) {
            self = Reason(rawValue: apiValue) ?? .unknown
        }
    }

    public let reason: Reason
    /// Lo que falta por pagar (0 si está cancelado o pagado).
    public let balanceDueCents: Int
    /// El texto de la API.
    public let message: String

    public init(reason: Reason, balanceDueCents: Int, message: String) {
        self.reason = reason
        self.balanceDueCents = balanceDueCents
        self.message = message
    }
}

public enum PaymentOutcome: Hashable, Sendable {
    case recorded(PaymentRecorded)
    case refused(PaymentRefusal)
}

/// Taquilla en la API. Vender y cobrar piden `Idempotency-Key`: un reintento sin respuesta lleva la misma.
///
/// Los datos que la API no acepta llegan como `StaffRejected`, con el motivo de cada dato (`fields`): el folio repetido
/// en `input.payment.reference` (venta) o `input.reference` (cobro), el nombre de una persona en
/// `input.attendees.<i>.name`…
public protocol BoxOfficeRepository: Sendable {
    /// Lo que costaría vender a estas personas ahora; con `expectedTotalCents`, `priceChanged` si cambió.
    func quote(_ request: BoxOfficeRequest, expectedTotalCents: Int?) async throws -> BoxOfficeQuoteOutcome
    /// Registrar y cobrar en puerta. `expectedTotalCents` es el total cotizado: si cambió, no cobra (`priceChanged`).
    func sell(
        _ request: BoxOfficeRequest,
        expectedTotalCents: Int,
        payment: DoorPaymentInput,
        idempotencyKey: UUID
    ) async throws -> BoxOfficeSaleOutcome
    /// Cobrar lo que falta (todo, o una parte si el registro tiene fecha límite de pago por delante).
    func recordPayment(_ request: PaymentRequest, idempotencyKey: UUID) async throws -> PaymentOutcome
}
