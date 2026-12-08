import AmistadAPI
import AmistadCore
import Foundation

/// Respuesta de `StaffTotals`.
struct StaffTotalsResponse: Decodable, Sendable {
    let staffTotals: TotalsDTO

    struct TotalsDTO: Decodable, Sendable {
        let eventId: String
        let checkinMode: String
        let generatedAt: Date
        let total: RowDTO
        let rows: [RowDTO]
    }

    struct RowDTO: Decodable, Sendable {
        let sessionId: String?
        let dayId: String?
        let label: String
        let registered: Int
        let arrived: Int
        let pendingPayment: Int
        let amountDueCents: Int
        let payments: [PaymentsDTO]
        let credentials: [CredentialsDTO]

        func toDomain() -> TotalsRow {
            TotalsRow(
                sessionId: sessionId,
                dayId: dayId,
                label: label,
                registered: registered,
                arrived: arrived,
                pendingPayment: pendingPayment,
                amountDueCents: amountDueCents,
                payments: payments.map { TotalsRow.Payments(method: PaymentMethod(apiValue: $0.method), count: $0.count, amountCents: $0.amountCents) },
                credentials: credentials.map { TotalsRow.Credentials(kind: CredentialKind(apiValue: $0.kind), count: $0.count) }
            )
        }
    }

    struct PaymentsDTO: Decodable, Sendable {
        let method: String
        let count: Int
        let amountCents: Int
    }

    struct CredentialsDTO: Decodable, Sendable {
        let kind: String
        let count: Int
    }

    func toDomain() -> StaffTotals {
        StaffTotals(
            eventId: staffTotals.eventId,
            checkinMode: CheckinMode(apiValue: staffTotals.checkinMode),
            generatedAt: staffTotals.generatedAt,
            total: staffTotals.total.toDomain(),
            rows: staffTotals.rows.map { $0.toDomain() }
        )
    }
}
