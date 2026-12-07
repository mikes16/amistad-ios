import AmistadCore
import Foundation

/// Mi familia: quiénes puedo registrar. Con sesión.
public protocol FamilyMembersRepository: Sendable {
    /// Mi familia: quiénes pueden ir. Yo voy primero. Vacía si la cuenta no tiene familia.
    func family() async throws -> [FamilyMember]
}

/// Lo que pide registrarse a un evento. Todo con sesión.
public protocol RegistrationRepository: FamilyMembersRepository {
    /// Lo que costaría registrarse ahora. No aparta nada.
    func quote(_ request: QuoteRequest) async throws -> RegistrationQuote
    /// Crea el registro. La API pide `Idempotency-Key`: con la misma llave contesta lo mismo que la primera
    /// vez, en lugar de crear otro registro.
    func register(_ request: RegistrationRequest, idempotencyKey: UUID) async throws -> RegistrationOutcome
}

/// Mis registros y los de mi familia: verlos y cancelarlos. Todo con sesión.
public protocol MyRegistrationsRepository: Sendable {
    /// Mis registros de los eventos que no han terminado (`upcoming`), o de los que ya terminaron (`past`).
    func registrations(_ scope: RegistrationScope) async throws -> [MyRegistration]
    /// Un registro completo.
    func registration(id: MyRegistration.ID) async throws -> RegistrationDetails
    /// Si se puede cancelar ahora y cuánto se devolvería.
    func cancellationQuote(for id: MyRegistration.ID) async throws -> CancellationQuote
    /// Cancela, si las reglas lo permiten. La API pide `Idempotency-Key`.
    func cancel(_ id: MyRegistration.ID, idempotencyKey: UUID) async throws -> CancellationOutcome
    /// Abre (o vuelve a abrir) el pago con tarjeta de un registro apartado. La API pide `Idempotency-Key`.
    func pay(_ request: PayRequest, idempotencyKey: UUID) async throws -> PayOutcome
}
