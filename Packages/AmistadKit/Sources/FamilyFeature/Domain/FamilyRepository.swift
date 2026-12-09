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

/// Las llaves de idempotencia de las mutaciones de la familia, compartidas por sus pantallas (la app arma una). Dos
/// reglas fijas, sin importar qué pantalla siga abierta ni qué contesten las demás acciones:
///
/// - **«Agregar»** es la única acción que crea algo nuevo cada vez. Su llave va por sus datos exactos y **solo la gasta
///   su propia respuesta** (éxito o error definitivo). Reintentar con los mismos datos, desde la misma hoja o desde
///   otra, repite la llave y la API contesta lo mismo: nunca agrega dos veces a la misma persona por un reintento.
/// - **Las demás** (editar, quitar, invitar, cancelar una invitación, aceptar y salir) son inofensivas si se repiten;
///   su riesgo es el contrario: repetir una llave vieja y recibir una respuesta guardada que ya no es verdad (una
///   invitación ya cancelada). Su llave va por acción, sujeto y datos (el sujeto es la persona; al aceptar y al salir,
///   yo), y la gasta su propia respuesta o **el intento** de cualquier otra acción sobre el mismo sujeto (también la
///   misma acción con otros datos): lo siguiente que se haga sobre ese sujeto es una intención nueva.
///
/// Reenviar exactamente lo mismo sin haber intentado otra cosa sobre ese sujeto repite la llave. Una petición en vuelo
/// conserva la llave con que salió; su respuesta tardía solo gasta esa llave, si todavía es la de su acción.
///
/// Límite conocido: «Agregar» sin respuesta, quitar a esa persona y agregarla otra vez con los mismos datos repite la
/// llave una vez (la API contesta lo guardado y no agrega a nadie); esa respuesta gasta la llave y el siguiente intento
/// ya la agrega.
@MainActor
public final class FamilyMutations {
    /// Lo que se manda, con sus datos: la misma acción con otros datos lleva otra llave.
    enum Action: Hashable {
        case add(NewMember)
        case update(personId: String, changes: MemberChanges)
        case remove(personId: String)
        case invite(personId: String)
        /// No lleva llave (la API no la pide), pero su intento cuenta como acción sobre esa persona.
        case cancelInvitation(personId: String)
        case leave
        case accept(token: String)

        /// Sobre quién es. «Agregar» no tiene: crea a alguien nuevo.
        var subject: Subject? {
            switch self {
            case .add: nil
            case .update(let personId, _), .remove(let personId), .invite(let personId), .cancelInvitation(let personId):
                .person(personId)
            case .leave, .accept: .me
            }
        }
    }

    enum Subject: Hashable {
        case person(String)
        /// Mi cuenta: aceptar una invitación y salir de la familia.
        case me
    }

    private let makeKey: () -> UUID
    /// Las llaves sin gastar.
    private var keys: [Action: UUID] = [:]

    /// - Parameter makeKey: cómo se crea cada llave; las pruebas las fijan.
    public init(makeKey: @escaping () -> UUID = { UUID() }) {
        self.makeKey = makeKey
    }

    /// Manda `action` con su llave. Su respuesta (lo que devuelva, o un error con que la API contestó que no lo hizo)
    /// gasta esa llave; sin respuesta, la llave se queda para el reintento.
    func run<Value>(_ action: Action, _ body: (UUID) async throws -> Value) async throws -> Value {
        attempt(action)
        let key = keys[action] ?? makeKey()
        keys[action] = key
        do {
            let value = try await body(key)
            answered(action, with: key)
            return value
        } catch {
            if Self.isAnswer(error) {
                answered(action, with: key)
            }
            throw error
        }
    }

    /// Manda una mutación sin llave (cancelar una invitación): su intento gasta las llaves de las demás acciones sobre
    /// su sujeto, llegue o no.
    func runWithoutKey<Value>(_ action: Action, _ body: () async throws -> Value) async throws -> Value {
        attempt(action)
        return try await body()
    }

    /// Se intenta `action`: las llaves de las demás acciones sobre el mismo sujeto ya no se repiten.
    private func attempt(_ action: Action) {
        guard let subject = action.subject else { return }
        keys = keys.filter { $0.key == action || $0.key.subject != subject }
    }

    /// Llegó la respuesta de un envío con `key`: se gasta, si todavía es la llave de `action` (la de un intento
    /// anterior que ya se gastó no toca la de ahora).
    private func answered(_ action: Action, with key: UUID) {
        if keys[action] == key {
            keys[action] = nil
        }
    }

    /// Lo que la API contesta cuando no hizo nada (y libera la llave): sus datos o el permiso (lo que lanzan las
    /// mutaciones de familia) y lo que decide antes de correrlas (la sesión, la versión, mantenimiento, el límite de
    /// peticiones, la operación, `features.familySharing`).
    private static let refusals: Set<String> = [
        "validation_failed", "not_found", "permission_denied", "forbidden",
        "unauthenticated", "update_required", "maintenance", "rate_limited",
        "unknown_operation", "invalid_operation", "feature_disabled", "not_configured",
    ]

    /// Si un error es la respuesta de la API a ese envío: un código que dice que no lo hizo. Sin conexión, sin código,
    /// la sesión sin comprobar, `idempotency_in_progress` (el primer envío sigue en curso), `internal_error` o un código
    /// que esta versión no conoce no son respuesta: no se sabe qué alcanzó a hacer, y la llave se queda.
    static func isAnswer(_ error: any Error) -> Bool {
        let appError = AppError(error)
        switch appError.reason {
        case .offline, .sessionUnverified:
            return false
        case .unauthenticated, .maintenance, .updateRequired, .failed:
            return appError.code.map(refusals.contains) ?? false
        }
    }
}
