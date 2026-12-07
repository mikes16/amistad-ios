import Foundation

// Las reglas de un evento: la app pinta el detalle y ofrece el registro según ellas. Las calcula la API
// (cupo, precios vigentes, si el registro está abierto); la app no las recalcula.

public enum PaymentMethod: String, Sendable {
    case card, cash, terminal, unknown

    public init(apiValue: String) {
        self = PaymentMethod(rawValue: apiValue) ?? .unknown
    }
}

/// Un bloque del detalle del evento.
public enum EventBlock: String, Sendable {
    case agenda, guests, included, sessions, unknown

    public init(apiValue: String) {
        self = EventBlock(rawValue: apiValue) ?? .unknown
    }
}

public enum PriceTierKind: String, Sendable {
    case advance, child, door, presale, regular, unknown

    public init(apiValue: String) {
        self = PriceTierKind(rawValue: apiValue) ?? .unknown
    }
}

/// Dónde vale una etapa de precio.
public enum PriceChannel: String, Sendable {
    case any
    case boxOffice = "box_office"
    case online
    case unknown

    public init(apiValue: String) {
        self = PriceChannel(rawValue: apiValue) ?? .unknown
    }
}

/// El anticipo que pide un apartado.
public enum DepositType: String, Sendable {
    case none, fixed, percent, unknown

    public init(apiValue: String) {
        self = DepositType(rawValue: apiValue) ?? .unknown
    }
}

public struct EventRules: Hashable, Sendable {
    public let registration: RegistrationRules
    public let payment: PaymentRules
    public let pricing: PricingRules
    public let display: DisplayRules

    public init(registration: RegistrationRules, payment: PaymentRules, pricing: PricingRules, display: DisplayRules) {
        self.registration = registration
        self.payment = payment
        self.pricing = pricing
        self.display = display
    }
}

public struct RegistrationRules: Hashable, Sendable {
    /// Si el evento tiene registro.
    public let enabled: Bool
    /// Si hoy se puede registrar: con registro, publicado y dentro de las fechas.
    public let open: Bool
    public let opensAt: Date?
    public let closesAt: Date?
    /// Cupo; `nil` sin límite.
    public let capacity: Int?
    /// Lugares que quedan; `nil` sin límite.
    public let available: Int?
    /// Máximo de personas por registro; `nil` sin límite.
    public let maxPartySize: Int?
    /// Si hay lista de espera.
    public let waitlist: Bool

    public init(
        enabled: Bool,
        open: Bool,
        opensAt: Date?,
        closesAt: Date?,
        capacity: Int?,
        available: Int?,
        maxPartySize: Int?,
        waitlist: Bool
    ) {
        self.enabled = enabled
        self.open = open
        self.opensAt = opensAt
        self.closesAt = closesAt
        self.capacity = capacity
        self.available = available
        self.maxPartySize = maxPartySize
        self.waitlist = waitlist
    }
}

public struct PaymentRules: Hashable, Sendable {
    /// Formas de pago aceptadas. Vacía: el evento es gratuito.
    public let methods: [PaymentMethod]
    public let payLater: PayLaterRules

    public init(methods: [PaymentMethod], payLater: PayLaterRules) {
        self.methods = methods
        self.payLater = payLater
    }

    public var isFree: Bool { methods.isEmpty }
}

/// Apartar ahora y pagar después.
public struct PayLaterRules: Hashable, Sendable {
    public let enabled: Bool
    /// Hasta cuándo se paga.
    public let payBy: Date?
    public let deposit: DepositType

    public init(enabled: Bool, payBy: Date?, deposit: DepositType) {
        self.enabled = enabled
        self.payBy = payBy
        self.deposit = deposit
    }
}

public struct PricingRules: Hashable, Sendable {
    /// Etiqueta destacada: «Preventa».
    public let badge: LocalizedText?
    /// Etapas, en orden.
    public let tiers: [PriceTier]

    public init(badge: LocalizedText?, tiers: [PriceTier]) {
        self.badge = badge
        self.tiers = tiers
    }

    /// El precio vigente para registrarse en la app: la etapa que vale ahora en línea, la de adultos si hay
    /// precio por edad. `nil` si ninguna vale ahora.
    public var currentTier: PriceTier? {
        let online = tiers.filter { $0.current && $0.channel != .boxOffice }
        return online.first { $0.kind != .child } ?? online.first
    }
}

/// Una etapa de precio, o un precio por edad.
public struct PriceTier: Identifiable, Hashable, Sendable {
    public let id: String
    /// «Preventa», «Anticipado».
    public let label: LocalizedText
    /// En centavos; puede ser cero.
    public let amount: Int
    /// Si vale en este momento.
    public let current: Bool
    public let kind: PriceTierKind
    public let channel: PriceChannel
    public let ageMin: Int?
    public let ageMax: Int?

    public init(
        id: String,
        label: LocalizedText,
        amount: Int,
        current: Bool,
        kind: PriceTierKind,
        channel: PriceChannel,
        ageMin: Int?,
        ageMax: Int?
    ) {
        self.id = id
        self.label = label
        self.amount = amount
        self.current = current
        self.kind = kind
        self.channel = channel
        self.ageMin = ageMin
        self.ageMax = ageMax
    }
}

/// Qué muestra el detalle del evento, además de lo de siempre.
public struct DisplayRules: Hashable, Sendable {
    /// Los bloques, en el orden en que se muestran.
    public let blocks: [EventBlock]
    /// Los renglones de «Qué incluye».
    public let included: [LocalizedText]

    public init(blocks: [EventBlock], included: [LocalizedText]) {
        self.blocks = blocks
        self.included = included
    }
}
