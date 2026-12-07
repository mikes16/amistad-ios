import AmistadCore
import Foundation

// Datos de ejemplo del registro, para las vistas previas, el repositorio falso y las pruebas.

public extension FamilyMember {
    /// Ana (yo), su esposo y su hija de 8 años.
    static let samples: [FamilyMember] = [
        FamilyMember(
            personId: "p_1",
            name: "Ana López",
            role: .adult,
            relationship: .founder,
            birthDate: Sample.day("1990-05-04"),
            isMe: true
        ),
        FamilyMember(
            personId: "p_2",
            name: "Luis Pérez",
            role: .adult,
            relationship: .spouse,
            birthDate: Sample.day("1988-02-10"),
            isMe: false
        ),
        FamilyMember(
            personId: "p_3",
            name: "Sofía Pérez",
            role: .child,
            relationship: .child,
            birthDate: Sample.day("2018-07-21"),
            isMe: false
        ),
    ]
}

public extension RegistrationDetails.Terms {
    /// Se cancela desde la app: hasta una semana antes se devuelve todo; hasta 48 horas, la mitad.
    static let sample = RegistrationDetails.Terms(
        cancelByAttendee: true,
        cancellationSteps: [
            RegistrationDetails.CancellationStep(untilHoursBefore: 168, refundPercent: 100),
            RegistrationDetails.CancellationStep(untilHoursBefore: 48, refundPercent: 50),
        ],
        paymentMethods: [.card, .cash],
        payLaterEnabled: true,
        payBy: Sample.date("2026-12-16T06:00:00Z"),
        depositRefundable: true,
        keepsPrice: true
    )
}

public extension RegistrationDetails {
    /// El registro completo de uno de mis registros: dos personas a $250.
    static func sample(_ registration: MyRegistration) -> RegistrationDetails {
        let pending = registration.status == .pendingPayment
        let total = pending ? registration.balanceDue : 50000
        return RegistrationDetails(
            id: registration.id,
            status: registration.status,
            total: total,
            amountPaid: pending ? 0 : total,
            balanceDue: registration.balanceDue,
            payBy: pending ? Sample.date("2026-12-16T06:00:00Z") : nil,
            paymentMethod: pending ? .cash : .card,
            attendees: [
                Attendee(id: "\(registration.id)_a1", name: "Ana López", amount: total / 2, isActive: true, personId: "p_1"),
                Attendee(id: "\(registration.id)_a2", name: "Luis Pérez", amount: total / 2, isActive: true, personId: "p_2"),
            ],
            terms: .sample,
            tickets: registration.tickets,
            event: registration.event,
            sessionId: nil,
            createdAt: Sample.date("2026-12-01T18:00:00Z"),
            cancelledAt: nil
        )
    }
}
