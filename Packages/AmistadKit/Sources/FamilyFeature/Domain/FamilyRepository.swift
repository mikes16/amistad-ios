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
/// reglas fijas, sin importar qué pantalla siga abierta ni qué contesten las demás acciones, y separadas por cuenta (las
/// de una cuenta siguen ahí cuando vuelve a entrar):
///
/// - **«Agregar»** es la única acción que crea algo nuevo cada vez. Su llave va por sus datos exactos y **solo la gasta
///   una respuesta con datos** (la persona agregada, la primera vez o la respuesta guardada). Ningún error la gasta: la
///   API contesta mantenimiento, versión, límite o sesión antes de mirar la llave, así que esos códigos no dicen nada de
///   un envío anterior; y cuando contesta un error no guarda nada. Reintentar con los mismos datos, desde la misma hoja o
///   desde otra, repite la llave: nunca agrega dos veces a la misma persona por un reintento. Mientras un «Agregar» va en
///   vuelo, otro con los mismos datos no se manda: espera el resultado del primero (el mismo, éxito o error).
/// - **Las demás** (editar, quitar, invitar, cancelar una invitación, aceptar y salir) son inofensivas si se repiten;
///   su riesgo es el contrario: repetir una llave vieja y recibir una respuesta guardada que ya no es verdad (una
///   invitación ya cancelada). Su llave va por acción, sujeto y datos (el sujeto es la persona; al aceptar y al salir,
///   yo), y la gasta su propia respuesta (también un error con que la API dice que no lo hizo) o **el intento** de
///   cualquier otra acción sobre el mismo sujeto (también la misma acción con otros datos): lo siguiente que se haga
///   sobre ese sujeto es una intención nueva.
///
/// Reenviar exactamente lo mismo sin haber intentado otra cosa sobre ese sujeto repite la llave. Una petición en vuelo
/// conserva la llave con que salió; su respuesta tardía solo gasta esa llave, si todavía es la de su acción.
///
/// Límites conocidos, aceptados:
/// - Las llaves viven en memoria: cerrar la app con un «Agregar» sin respuesta y volver a agregar a la misma persona al
///   abrir manda llave nueva (al abrir, la familia se recarga y la persona ya se ve si se agregó).
/// - Pasadas 24 h la API olvida la llave: un reintento tan tardío agrega otra vez.
/// - «Agregar» sin respuesta, y luego quitar o editar a esa persona y agregar otra con los datos originales: la llave se
///   repite una vez (la API contesta lo guardado y no agrega a nadie); esa respuesta la gasta y el siguiente intento ya
///   agrega.
/// - Otro teléfono cancela la invitación (o hace hijo a la persona) mientras la mía quedó sin respuesta: el reintento
///   repite la llave y comparte una vez un enlace que ya no sirve; esa respuesta gasta la llave y la pantalla se corrige
///   al recargar.
/// - Salir y volver a la misma familia no gasta las llaves de sus personas: invitar sin respuesta, salir, volver e
///   invitar repite la llave (la invitación sigue siendo válida salvo que otro la haya cancelado, el caso anterior).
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

        /// «Agregar»: crea a alguien nuevo cada vez.
        var isAddition: Bool {
            if case .add = self { true } else { false }
        }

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

    /// Un «Agregar» en vuelo de una cuenta, con sus datos.
    private struct Addition: Hashable {
        let account: String?
        let member: NewMember
    }

    private let account: @MainActor () -> String?
    private let makeKey: () -> UUID
    /// Las llaves sin gastar, por cuenta (`nil`: sin llave de cuenta).
    private var keys: [String?: [Action: UUID]] = [:]
    /// Los «Agregar» en vuelo, con quienes esperan su resultado.
    private var additions: [Addition: [CheckedContinuation<Family.Member, any Error>]] = [:]

    /// - Parameters:
    ///   - account: la llave de la cuenta con sesión (`SessionAccount.accountKey`): las llaves de cada cuenta van aparte.
    ///   - makeKey: cómo se crea cada llave; las pruebas las fijan.
    public init(account: @escaping @MainActor () -> String? = { nil }, makeKey: @escaping () -> UUID = { UUID() }) {
        self.account = account
        self.makeKey = makeKey
    }

    /// «Agregar» `member` con su llave. Si ya va uno en vuelo con los mismos datos (de esta cuenta), no se manda otro:
    /// se espera el resultado de ese.
    func add(_ member: NewMember, _ body: (UUID) async throws -> Family.Member) async throws -> Family.Member {
        let addition = Addition(account: account(), member: member)
        if additions[addition] != nil {
            return try await withCheckedThrowingContinuation { additions[addition, default: []].append($0) }
        }
        additions[addition] = []
        let result: Result<Family.Member, any Error>
        do {
            result = .success(try await run(.add(member), body))
        } catch {
            result = .failure(error)
        }
        for waiting in additions.removeValue(forKey: addition) ?? [] {
            waiting.resume(with: result)
        }
        return try result.get()
    }

    /// Manda `action` con su llave. Su respuesta (lo que devuelva; salvo en «Agregar», también un error con que la API
    /// contestó que no lo hizo) gasta esa llave; sin respuesta, la llave se queda para el reintento.
    func run<Value>(_ action: Action, _ body: (UUID) async throws -> Value) async throws -> Value {
        let owner = account()
        attempt(action, owner: owner)
        let key = keys[owner]?[action] ?? makeKey()
        keys[owner, default: [:]][action] = key
        do {
            let value = try await body(key)
            answered(action, with: key, owner: owner)
            return value
        } catch {
            // A «Agregar» no la gasta ningún error: solo una respuesta con datos.
            if !action.isAddition, Self.isAnswer(error) {
                answered(action, with: key, owner: owner)
            }
            throw error
        }
    }

    /// Manda una mutación sin llave (cancelar una invitación): su intento gasta las llaves de las demás acciones sobre
    /// su sujeto, llegue o no.
    func runWithoutKey<Value>(_ action: Action, _ body: () async throws -> Value) async throws -> Value {
        attempt(action, owner: account())
        return try await body()
    }

    /// Se intenta `action`: las llaves de las demás acciones sobre el mismo sujeto ya no se repiten.
    private func attempt(_ action: Action, owner: String?) {
        guard let subject = action.subject, let mine = keys[owner] else { return }
        keys[owner] = mine.filter { $0.key == action || $0.key.subject != subject }
    }

    /// Llegó la respuesta de un envío con `key`: se gasta, si todavía es la llave de `action` (la de un intento
    /// anterior que ya se gastó no toca la de ahora).
    private func answered(_ action: Action, with key: UUID, owner: String?) {
        if keys[owner]?[action] == key {
            keys[owner]?[action] = nil
        }
    }

    /// Lo que la API contesta cuando ese envío no hizo nada: sus datos o el permiso (lo que lanzan las mutaciones de
    /// familia) y lo que decide antes de correrlas (la sesión, la versión, mantenimiento, el límite de peticiones, la
    /// operación, `features.familySharing`). Gasta la llave de las acciones que no son «Agregar», donde repetir una
    /// llave vieja es el riesgo.
    private static let refusals: Set<String> = [
        "validation_failed", "not_found", "permission_denied", "forbidden",
        "unauthenticated", "update_required", "maintenance", "rate_limited",
        "unknown_operation", "invalid_operation", "feature_disabled", "not_configured",
    ]

    /// Si un error es la respuesta de la API a ese envío (en las acciones que no son «Agregar»): un código que dice que
    /// no lo hizo. Sin conexión, sin código, la sesión sin comprobar, `idempotency_in_progress` (el primer envío sigue en
    /// curso), `internal_error` o un código que esta versión no conoce no son respuesta: la llave se queda.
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
