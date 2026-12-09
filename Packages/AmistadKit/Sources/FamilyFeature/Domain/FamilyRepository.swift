import AmistadCore
import Foundation

/// Mi familia en la API. Todo pide sesión, salvo la vista previa de una invitación. Las seis mutaciones que cambian
/// a alguien o a la familia llevan `Idempotency-Key` (opcional en la API): con la misma llave, repetir la llamada
/// contesta lo mismo sin hacerlo dos veces (quien llama la repite tras una falla sin respuesta: `FamilyMutation`).
///
/// Si la API no acepta un dato (`validation_failed` con sus campos), las operaciones lanzan `MemberRejected` con el
/// mensaje de cada dato.
public protocol FamilyRepository: Sendable {
    /// Mi familia, con quién soy yo. `nil` si mi cuenta no pertenece a ninguna.
    func family() async throws -> Family?
    /// Agrega a alguien sin cuenta. Devuelve cómo quedó (no soy yo).
    func add(_ member: NewMember, idempotencyKey: UUID) async throws -> Family.Member
    /// Edita a alguien sin cuenta. Hacerlo hijo cancela su invitación vigente.
    func update(_ personId: String, changes: MemberChanges, idempotencyKey: UUID) async throws -> Family.Member
    /// Quita a alguien sin cuenta, si no tiene lugar en eventos que no han terminado.
    func remove(_ personId: String, idempotencyKey: UUID) async throws -> MemberRemoval
    /// Crea la invitación de un adulto sin cuenta y cancela la anterior. Pide `features.familySharing`.
    func invite(_ personId: String, idempotencyKey: UUID) async throws -> CreatedInvitation
    func cancelInvitation(id: String) async throws -> InvitationCancellation
    /// Salgo de mi familia: se van conmigo los registros donde la única persona con lugar soy yo y mis entradas de
    /// lista de espera de un lugar; los demás se quedan.
    func leave(idempotencyKey: UUID) async throws -> LeaveOutcome
    /// La vista previa de una invitación. `nil` si ya no se puede aceptar (no existe, venció, se canceló o ya se
    /// usó: la API no dice cuál). Pública.
    func invitation(token: String) async throws -> InvitationPreview?
    /// Acepta una invitación: mi cuenta toma el lugar de la persona invitada. Aceptar otra vez una que ya acepté
    /// contesta la familia.
    func accept(token: String, idempotencyKey: UUID) async throws -> AcceptOutcome
}

/// Mis registros próximos, para decir qué eventos impiden quitar a alguien. Los da la app, con Registro: Familia no
/// lo conoce.
public protocol UpcomingRegistrationsRepository: Sendable {
    func upcomingRegistrations() async throws -> [MyRegistration]
}

/// Una mutación de la familia con su `Idempotency-Key` (ver `RetryKey`): si falla sin respuesta, la misma acción con
/// los mismos datos repite la llave y la API contesta lo mismo en lugar de hacerlo otra vez (reintentar «Agregar» no
/// duplica a la persona); una respuesta gasta la llave.
@MainActor
final class FamilyMutation<Action: Equatable> {
    private var keys: RetryKey<Action>

    init(makeKey: @escaping () -> UUID) {
        keys = RetryKey(makeKey: makeKey)
    }

    func callAsFunction<Value>(_ action: Action, _ body: (UUID) async throws -> Value) async throws -> Value {
        let key = keys.key(for: action)
        let value = try await body(key)
        keys.answered(action)
        return value
    }
}
