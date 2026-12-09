import AmistadCore
import Foundation

/// Mi familia en la API. Todo pide sesión, salvo la vista previa de una invitación. Las seis mutaciones que cambian
/// a alguien o a la familia llevan `Idempotency-Key` (opcional en la API): con la misma llave, repetir la llamada
/// contesta lo mismo sin hacerlo dos veces (quien llama la repite tras una falla sin respuesta: `FamilyMutations`).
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

/// Las llaves de idempotencia de las mutaciones de la familia (ver `RetryKey`), una sola para todas: si una falla sin
/// respuesta, la misma acción con los mismos datos repite la llave y la API contesta lo mismo en lugar de hacerlo otra
/// vez (reintentar «Agregar» no duplica a la persona). **Cualquier mutación de la familia que sí recibió respuesta gasta
/// las llaves pendientes de las demás** (también cancelar una invitación, que no lleva llave): después de otro cambio,
/// repetir la llave haría que la API contestara lo de antes (una invitación ya cancelada, como si siguiera vigente).
/// La comparten las pantallas de la familia (la app arma una).
@MainActor
public final class FamilyMutations {
    /// Lo que se manda, con sus datos: la misma acción con otros datos lleva otra llave.
    enum Action: Equatable {
        case add(NewMember)
        case update(personId: String, changes: MemberChanges)
        case remove(personId: String)
        case invite(personId: String)
        case leave
        case accept(token: String)
    }

    private let makeKey: () -> UUID
    private var keys: RetryKey<Action>

    /// - Parameter makeKey: cómo se crea cada llave; las pruebas las fijan.
    public init(makeKey: @escaping () -> UUID = { UUID() }) {
        self.makeKey = makeKey
        keys = RetryKey(makeKey: makeKey)
    }

    /// Manda `action` con su llave. Con respuesta (lo que devuelva), ninguna llave pendiente se repite.
    func run<Value>(_ action: Action, _ body: (UUID) async throws -> Value) async throws -> Value {
        let key = keys.key(for: action)
        let value = try await body(key)
        answered()
        return value
    }

    /// Otra mutación de la familia recibió respuesta: ninguna llave pendiente se repite.
    func answered() {
        keys = RetryKey(makeKey: makeKey)
    }
}
