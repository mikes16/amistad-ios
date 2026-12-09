import AmistadCore
import Foundation
import Observation

/// «Quiero unirme», en una hoja: dice qué se le comparte a quien dirige el grupo (mi nombre y mi celular, de mi
/// perfil), lo muestra y manda la solicitud.
///
/// - Con sesión la API toma nombre y celular de mi perfil; lo que se manda aquí solo llena lo que al perfil le falta.
///   Un celular del perfil que no cumple la regla única (`PhoneNumber`: uno guardado antes de la regla) la API no lo
///   usa. Entonces, o si el perfil no tiene, el celular se pide aquí: se manda con la solicitud y no se guarda en el
///   perfil.
/// - Si aun así la API contesta que falta el celular (`validation_failed` en `input.phone`: el perfil cambió
///   entretanto, o no aceptó el escrito), se pide aquí mismo, con su texto.
/// - Si la sesión terminó (la API contestó `unauthenticated` y la sesión se cerró), se ofrece entrar (`signIn()`): el
///   detalle abre «Entrar» y, con la cuenta lista, vuelve a abrir esta hoja. Si la sesión sigue pero no se pudo
///   comprobar, se dice y se puede reintentar.
/// - El botón se apaga mientras se manda; si falla la red, se puede reintentar. La API contesta lo mismo si ya
///   había una solicitud, así que el teléfono no las recuerda.
/// - Lo que se muestra del perfil y la respuesta son de la sesión con que se abrió: si cambia, no se muestran.
@MainActor
@Observable
public final class GroupJoinViewModel {
    /// Mi perfil, como lo da la API.
    public private(set) var state: ViewState<Me> = .loading
    /// El celular que se escribe aquí, si mi perfil no tiene.
    public var phone = "" {
        didSet { phoneProblem = nil }
    }
    /// Qué tiene mal el celular escrito.
    public private(set) var phoneProblem: String?
    public private(set) var isSending = false
    /// Por qué no se pudo mandar, con su texto.
    public private(set) var problem: String?
    /// Ya no tiene caso volver a intentar (el grupo ya no está): solo se cierra.
    public private(set) var isBlocked = false
    /// Se mandó: el mensaje de la API.
    public private(set) var sentMessage: String?

    public let groupName: String

    private let groupId: GroupSummary.ID
    private let repository: any GroupsRepository
    private let profiles: any JoinProfileRepository
    private let session: any SessionStatus
    private let generation: Int
    private let sent: @MainActor () -> Void
    private let gone: @MainActor () -> Void
    private let signInAgain: @MainActor () -> Void
    /// La API dijo que no tiene un celular que sirva (`input.phone`): se pide aquí aunque el perfil tenga uno.
    private var phoneAskedByAPI = false

    /// - Parameters:
    ///   - sent: se mandó la solicitud (el detalle dice «Solicitud enviada»).
    ///   - gone: la API dijo que el grupo ya no está (el detalle deja de ofrecer unirse).
    ///   - signIn: la sesión terminó y la persona quiere entrar otra vez (el detalle abre «Entrar» y sigue después).
    public init(
        group: GroupSummary,
        repository: any GroupsRepository,
        profiles: any JoinProfileRepository,
        session: any SessionStatus,
        sent: @escaping @MainActor () -> Void,
        gone: @escaping @MainActor () -> Void = {},
        signIn: @escaping @MainActor () -> Void = {}
    ) {
        groupId = group.id
        groupName = group.name
        self.repository = repository
        self.profiles = profiles
        self.session = session
        self.sent = sent
        self.gone = gone
        signInAgain = signIn
        generation = session.generation
    }

    /// La sesión cambió (salió, o es otra cuenta: cada una cambia la generación) desde que se abrió: ya no se puede
    /// seguir aquí.
    public var sessionChanged: Bool {
        session.generation != generation
    }

    /// La sesión terminó desde que se abrió (también porque la API contestó `unauthenticated` al mandar): en lugar de un
    /// error, se ofrece entrar otra vez (`signIn()`).
    public var needsSignIn: Bool {
        sessionChanged && !session.isSignedIn && sentMessage == nil
    }

    /// «Iniciar sesión», con la sesión terminada: el detalle abre «Entrar» y, con la cuenta lista, vuelve a esta hoja.
    public func signIn() {
        guard needsSignIn else { return }
        signInAgain()
    }

    /// Mi nombre, como lo verá quien dirige el grupo.
    public var name: String? {
        current.map(\.name).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Mi celular del perfil, si cumple la regla de la API (`PhoneNumber`); `nil` si no tiene o si no la cumple: la API
    /// no lo usaría, y se pide aquí.
    public var profilePhone: String? {
        current?.phone.flatMap { PhoneNumber.isValid($0) ? PhoneNumber.trimmed($0) : nil }
    }

    /// Mi perfil tiene un celular, pero no cumple la regla de la API (uno guardado antes de la regla): por eso se pide
    /// aquí.
    public var profilePhoneIsIncomplete: Bool {
        guard let phone = current?.phone else { return false }
        return !PhoneNumber.trimmed(phone).isEmpty && !PhoneNumber.isValid(phone)
    }

    /// El celular se escribe aquí: mi perfil no tiene uno que sirva, o la API lo pidió.
    public var needsPhone: Bool { current != nil && (profilePhone == nil || phoneAskedByAPI) }

    /// Lo que se dice debajo del celular que se escribe aquí: por qué se pide.
    public var phoneHelp: String {
        let why = if profilePhoneIsIncomplete {
            "El celular de tu perfil no está completo."
        } else if profilePhone == nil {
            "Tu perfil no tiene celular."
        } else {
            "Escribe tu celular."
        }
        return "\(why) Se manda solo con esta solicitud; no se guarda en tu perfil."
    }

    /// Se puede mandar: con el perfil de esta sesión, sin otra petición en camino y sin haber mandado ya.
    public var canSend: Bool {
        current != nil && !isSending && !isBlocked && sentMessage == nil
    }

    /// Pide mi perfil. Lo que llega se muestra solo mientras la sesión sea la de cuando se abrió (`current`).
    public func load() async {
        state.startLoading()
        do {
            state = .loaded(try await profiles.me())
        } catch {
            // Cancelada (se cerró la hoja): no es un error.
            guard !isCancellation(error) else { return }
            state.fail(with: error)
        }
    }

    /// Manda la solicitud. Un segundo toque mientras va la primera no manda otra.
    public func send() async {
        guard canSend, let me = current else { return }
        var typed: String?
        if needsPhone {
            guard PhoneNumber.isValid(phone) else {
                phoneProblem = PhoneNumber.problem
                return
            }
            typed = PhoneNumber.trimmed(phone)
        }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            let message = try await repository.requestToJoin(groupId: groupId, name: Self.nameToSend(me.name), phone: typed)
            guard !sessionChanged else { return }
            sentMessage = message.isEmpty ? "Recibimos tu solicitud." : message
            sent()
        } catch let rejected as JoinPhoneRejected {
            guard !sessionChanged else { return }
            // No hay un celular que sirva, ni en el perfil ni en lo escrito: se pide aquí mismo.
            phoneAskedByAPI = true
            phoneProblem = rejected.message.isEmpty ? PhoneNumber.problem : rejected.message
        } catch {
            // Si la sesión terminó (la API contestó `unauthenticated`), `needsSignIn` ofrece entrar.
            guard !sessionChanged else { return }
            let appError = AppError(error)
            if appError.code == "not_found" {
                isBlocked = true
                problem = "Este grupo ya no está en el directorio."
                gone()
            } else {
                problem = Self.text(for: appError)
            }
        }
    }

    /// El perfil, si es de la sesión con que se abrió.
    private var current: Me? {
        sessionChanged ? nil : state.value
    }

    /// Lo más largo que acepta la API en el nombre de una solicitud (`MaxLength(120)`, en unidades de JavaScript). El
    /// perfil acepta hasta 200.
    static let maxNameLength = 120

    /// El nombre que se manda: el del perfil (con sesión la API usa ese de todos modos), sin pasar de lo que acepta la
    /// API aquí; si no, contesta `validation_failed` en `input.name` y la solicitud no sale. Se corta entre letras, nunca
    /// a media letra.
    static func nameToSend(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        var kept = ""
        var length = 0
        for character in name {
            length += character.utf16.count
            guard length <= maxNameLength else { break }
            kept.append(character)
        }
        return kept
    }

    static func text(for error: AppError) -> String {
        if error.reason == .sessionUnverified {
            // La sesión sigue, pero la API no pudo comprobarla (`unauthenticated` sin cerrar la sesión): se reintenta.
            return error.message
        }
        switch error.code {
        case "rate_limited":
            // El texto de toda la app (con cuánto esperar, si el servidor lo dijo).
            return error.message
        default:
            return Sentences.join("No pudimos mandar tu solicitud.", error.message)
        }
    }
}
