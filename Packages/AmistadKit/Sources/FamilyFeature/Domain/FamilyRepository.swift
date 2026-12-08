import AmistadCore
import Foundation

/// Mi familia en la API. Todo pide sesión, salvo la vista previa de una invitación. Ninguna operación pide
/// `Idempotency-Key`: la API no la pide para la familia.
///
/// Si la API no acepta un dato (`validation_failed` con sus campos), las operaciones lanzan `MemberRejected` con el
/// mensaje de cada dato.
public protocol FamilyRepository: Sendable {
    /// Mi familia, con quién soy yo. `nil` si mi cuenta no pertenece a ninguna.
    func family() async throws -> Family?
    /// Agrega a alguien sin cuenta. Devuelve cómo quedó (no soy yo).
    func add(_ member: NewMember) async throws -> Family.Member
    /// Edita a alguien sin cuenta. Hacerlo hijo cancela su invitación vigente.
    func update(_ personId: String, changes: MemberChanges) async throws -> Family.Member
    /// Quita a alguien sin cuenta, si no tiene lugar en eventos que no han terminado.
    func remove(_ personId: String) async throws -> MemberRemoval
    /// Crea la invitación de un adulto sin cuenta y cancela la anterior. Pide `features.familySharing`.
    func invite(_ personId: String) async throws -> CreatedInvitation
    func cancelInvitation(id: String) async throws -> InvitationCancellation
    func leave() async throws -> LeaveOutcome
    /// La vista previa de una invitación. `nil` si ya no se puede aceptar (no existe, venció, se canceló o ya se
    /// usó: la API no dice cuál). Pública.
    func invitation(token: String) async throws -> InvitationPreview?
    /// Acepta una invitación: mi cuenta toma el lugar de la persona invitada.
    func accept(token: String) async throws -> AcceptOutcome
}

/// Mis registros próximos, para decir qué eventos impiden quitar a alguien. Los da la app, con Registro: Familia no
/// lo conoce.
public protocol UpcomingRegistrationsRepository: Sendable {
    func upcomingRegistrations() async throws -> [MyRegistration]
}
