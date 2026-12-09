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

/// Las llaves de idempotencia de las mutaciones de la familia, compartidas por sus pantallas (la app arma una).
///
/// - Una llave por acción y sus datos: si una falla sin respuesta, la misma acción con los mismos datos repite la
///   llave y la API contesta lo mismo en lugar de hacerlo otra vez (reintentar «Agregar» no duplica a la persona). La
///   misma acción con otros datos lleva otra.
/// - Con respuesta, la llave de esa acción se gasta.
/// - **Una mutación de la familia que sí recibió respuesta gasta las llaves de las demás** (también cancelar una
///   invitación, que no lleva llave): después de otro cambio, repetir una llave haría que la API contestara lo de
///   antes (una invitación ya cancelada, como si siguiera vigente). Salvo dos:
///   - la de una acción que sigue en vuelo (todavía no se sabe si llegó);
///   - la de la última acción sin respuesta de una pantalla que sigue abierta (`holder`): desde ahí todavía se puede
///     reintentar con los mismos datos. Deja de contar cuando esa pantalla hace otra cosa (cancelar la invitación
///     que quedó sin respuesta, por ejemplo) o se cierra.
@MainActor
public final class FamilyMutations {
    /// Lo que se manda, con sus datos: la misma acción con otros datos lleva otra llave.
    enum Action: Hashable {
        case add(NewMember)
        case update(personId: String, changes: MemberChanges)
        case remove(personId: String)
        case invite(personId: String)
        case leave
        case accept(token: String)
    }

    /// La última acción de una pantalla, mientras la pantalla exista.
    private struct Hold {
        weak var holder: AnyObject?
        let action: Action?
    }

    private let makeKey: () -> UUID
    /// Las llaves sin gastar, de acciones sin respuesta.
    private var keys: [Action: UUID] = [:]
    /// Cuántas veces va cada acción en camino ahora.
    private var inFlight: [Action: Int] = [:]
    /// La última acción de cada pantalla (`nil`: una sin llave, como cancelar una invitación).
    private var holds: [ObjectIdentifier: Hold] = [:]

    /// - Parameter makeKey: cómo se crea cada llave; las pruebas las fijan.
    public init(makeKey: @escaping () -> UUID = { UUID() }) {
        self.makeKey = makeKey
    }

    /// Manda `action` con su llave desde la pantalla `holder`. Con respuesta (lo que devuelva), su llave y las de las
    /// demás se gastan, salvo las que siguen en vuelo o esperan su reintento en una pantalla abierta.
    func run<Value>(_ action: Action, by holder: AnyObject, _ body: (UUID) async throws -> Value) async throws -> Value {
        let key = keys[action] ?? makeKey()
        keys[action] = key
        let id = ObjectIdentifier(holder)
        holds[id] = Hold(holder: holder, action: action)
        inFlight[action, default: 0] += 1
        let value: Value
        do {
            value = try await body(key)
        } catch {
            // Sin respuesta (o sin saber si llegó): la llave se queda para el reintento.
            landed(action)
            throw error
        }
        landed(action)
        if holds[id]?.holder === holder, holds[id]?.action == action {
            holds[id] = nil
        }
        // También la suya, salvo que la misma acción siga en vuelo o esperando su reintento en otra pantalla.
        spend()
        return value
    }

    /// Manda una mutación sin llave (cancelar una invitación) desde la pantalla `holder`: es su última acción, y con
    /// respuesta gasta las llaves de las demás como cualquier otra.
    func run<Value>(by holder: AnyObject, _ body: () async throws -> Value) async throws -> Value {
        holds[ObjectIdentifier(holder)] = Hold(holder: holder, action: nil)
        let value = try await body()
        spend()
        return value
    }

    private func landed(_ action: Action) {
        let remaining = (inFlight[action] ?? 1) - 1
        inFlight[action] = remaining > 0 ? remaining : nil
    }

    /// Una mutación recibió respuesta: se gastan las llaves que nadie puede reintentar ya.
    private func spend() {
        holds = holds.filter { $0.value.holder != nil }
        let held = Set(holds.values.compactMap(\.action))
        keys = keys.filter { inFlight[$0.key] != nil || held.contains($0.key) }
    }
}
