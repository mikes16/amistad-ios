import AmistadCore
import Foundation

/// Cómo va un evento (permiso Totales, `staffTotals`): inscritos, llegadas, gafetes y pagos, por función (o por día,
/// con una entrada por día) y en total, dentro de mi alcance. Es de solo lectura y no se guarda entre sesiones.
public struct StaffTotals: Hashable, Sendable {
    public let eventId: String
    public let checkinMode: CheckinMode
    /// Cuándo los calculó el servidor.
    public let generatedAt: Date
    /// La suma de las filas de mi alcance.
    public let total: TotalsRow
    /// Por función, o por día con una entrada por día; vacío si el evento no tiene ninguna.
    public let rows: [TotalsRow]

    public init(eventId: String, checkinMode: CheckinMode, generatedAt: Date, total: TotalsRow, rows: [TotalsRow]) {
        self.eventId = eventId
        self.checkinMode = checkinMode
        self.generatedAt = generatedAt
        self.total = total
        self.rows = rows
    }
}

/// Una fila de los totales: una función, un día o el total.
public struct TotalsRow: Hashable, Sendable {
    /// Lo pagado con una forma de pago: cuántos pagos y cuánto (neto de reembolsos).
    public struct Payments: Hashable, Sendable {
        public let method: PaymentMethod
        public let count: Int
        public let amountCents: Int

        public init(method: PaymentMethod, count: Int, amountCents: Int) {
            self.method = method
            self.count = count
            self.amountCents = amountCents
        }
    }

    /// Cuántas personas recibieron un gafete, pulsera o kit.
    public struct Credentials: Hashable, Sendable {
        public let kind: CredentialKind
        public let count: Int

        public init(kind: CredentialKind, count: Int) {
            self.kind = kind
            self.count = count
        }
    }

    public let sessionId: String?
    public let dayId: String?
    /// Como la manda la API: «2026-12-12» (un día), «2026-12-12 18:00» (una función) o «Total».
    public let label: String
    /// Personas inscritas (confirmadas o con pago pendiente).
    public let registered: Int
    /// De ellas, las que ya llegaron.
    public let arrived: Int
    /// De ellas, con pago pendiente.
    public let pendingPayment: Int
    /// Lo que falta por cobrar.
    public let amountDueCents: Int
    public let payments: [Payments]
    public let credentials: [Credentials]

    public init(
        sessionId: String?,
        dayId: String?,
        label: String,
        registered: Int,
        arrived: Int,
        pendingPayment: Int,
        amountDueCents: Int,
        payments: [Payments],
        credentials: [Credentials]
    ) {
        self.sessionId = sessionId
        self.dayId = dayId
        self.label = label
        self.registered = registered
        self.arrived = arrived
        self.pendingPayment = pendingPayment
        self.amountDueCents = amountDueCents
        self.payments = payments
        self.credentials = credentials
    }
}

/// Los totales de un evento en la API.
public protocol TotalsRepository: Sendable {
    func totals(eventId: String) async throws -> StaffTotals
}
