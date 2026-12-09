import AmistadCore
import Foundation
import Observation

/// «Quiero unirme», en una hoja: dice qué se le comparte a quien dirige el grupo (mi nombre y mi celular, de mi
/// perfil), lo muestra y manda la solicitud.
///
/// - Si mi perfil no tiene celular, se pide aquí: la API acepta la solicitud sin él, pero entonces no lleva cómo
///   contactarme. Se manda con la solicitud (la API lo usa solo si al perfil le falta) y no se guarda en el perfil.
/// - Si el celular de mi perfil no le sirve a la API (`ContactPhone`), la API lo rechaza aunque se escriba otro
///   aquí: con sesión manda el del perfil. Entonces no se ofrece mandar y se lleva a «Mi cuenta» a corregirlo.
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

    /// - Parameters:
    ///   - sent: se mandó la solicitud (el detalle dice «Solicitud enviada»).
    ///   - gone: la API dijo que el grupo ya no está (el detalle deja de ofrecer unirse).
    public init(
        group: GroupSummary,
        repository: any GroupsRepository,
        profiles: any JoinProfileRepository,
        session: any SessionStatus,
        sent: @escaping @MainActor () -> Void,
        gone: @escaping @MainActor () -> Void = {}
    ) {
        groupId = group.id
        groupName = group.name
        self.repository = repository
        self.profiles = profiles
        self.session = session
        self.sent = sent
        self.gone = gone
        generation = session.generation
    }

    /// La sesión cambió (salió, o es otra cuenta: cada una cambia la generación) desde que se abrió: ya no se puede
    /// seguir aquí.
    public var sessionChanged: Bool {
        session.generation != generation
    }

    /// Mi nombre, como lo verá quien dirige el grupo.
    public var name: String? {
        current.map(\.name).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Mi celular del perfil; `nil` si no tiene (se pide aquí).
    public var profilePhone: String? {
        current?.phone.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// Mi perfil no tiene celular: se escribe aquí.
    public var needsPhone: Bool { current != nil && profilePhone == nil }

    /// El celular de mi perfil no le sirve a la API (`ContactPhone.hasValidDigits`): hay que corregirlo en «Mi
    /// cuenta», porque con sesión la API usa el del perfil.
    public var profilePhoneIsIncomplete: Bool {
        profilePhone.map { !ContactPhone.hasValidDigits($0) } ?? false
    }

    /// Se puede mandar: con el perfil de esta sesión (y un celular que sirva), sin otra petición en camino y sin
    /// haber mandado ya.
    public var canSend: Bool {
        current != nil && !profilePhoneIsIncomplete && !isSending && !isBlocked && sentMessage == nil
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
            let trimmed = ContactPhone.trimmed(phone)
            guard ContactPhone.isValid(trimmed) else {
                phoneProblem = "Escribe un celular válido: 10 dígitos, o con la lada del país."
                return
            }
            typed = trimmed
        }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            let message = try await repository.requestToJoin(groupId: groupId, name: me.name.isEmpty ? nil : me.name, phone: typed)
            guard !sessionChanged else { return }
            sentMessage = message.isEmpty ? "Recibimos tu solicitud." : message
            sent()
        } catch {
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

    static func text(for error: AppError) -> String {
        switch error.code {
        case "validation_failed":
            // El celular y el nombre ya se revisaron aquí con las reglas de la API: lo que queda es que la solicitud
            // salió sin token (la API la toma como sin sesión y le faltan datos).
            return "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento."
        case "rate_limited":
            // El texto de toda la app (con cuánto esperar, si el servidor lo dijo).
            return error.message
        default:
            return Sentences.join("No pudimos mandar tu solicitud.", error.message)
        }
    }
}
