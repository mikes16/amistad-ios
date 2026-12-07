import AmistadCore
import Foundation
import Observation

/// Un boleto que alguien compartió, abierto desde su enlace (`/boleto/<token>`): se ve sin cuenta y se puede
/// guardar en mis boletos.
///
/// Guardarlo pide cuenta: sin sesión, «Guardar en mis boletos» abre «Iniciar sesión» (`sheet == .signIn`) y, si
/// entra, la app avisa cuando la cuenta queda lista (`accountReadinessChanged(_:)`) y se guarda solo, con esa
/// misma sesión. Un enlace se guarda en una sola cuenta.
@MainActor
@Observable
public final class SharedTicketViewModel {
    /// La hoja que pide abrir.
    public enum Sheet: String, Identifiable, Sendable {
        case signIn

        public var id: String { rawValue }
    }

    public private(set) var state: ViewState<SharedTicketContent> = .loading
    public private(set) var isSaving = false
    /// Ya quedó en mis boletos (con la sesión de ahora).
    public var isSaved: Bool { saved != nil && saved == session.generation }
    /// Lo que se le dice a la persona si no se pudo guardar.
    public var notice: String?
    /// La hoja abierta; la app la presenta y la vuelve `nil` al cerrarse.
    public var sheet: Sheet? {
        didSet {
            guard sheet == nil, continuation == .waitingForSignIn else { return }
            // Se cerró «Iniciar sesión»: se guarda cuando la cuenta quede lista con la sesión de ahora. Si no entró,
            // entrar después cambia la generación y ya no se guarda solo.
            continuation = .signedIn(generation: session.generation)
        }
    }

    private enum Continuation: Equatable {
        case waitingForSignIn
        case signedIn(generation: Int)
    }

    private let token: String
    private let repository: any TicketsRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    /// La sesión con la que se guardó.
    private var saved: Int?
    private var continuation: Continuation?
    private var isAccountReady = false

    /// - Parameter token: el token del enlace. Solo se usa para pedir el boleto y guardarlo; no se muestra.
    public init(
        token: String,
        repository: any TicketsRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges
    ) {
        self.token = token
        self.repository = repository
        self.session = session
        self.changes = changes
    }

    /// Pide el boleto del enlace (es público).
    public func load() async {
        state.startLoading()
        do {
            state = .loaded(SharedTicketContent(try await repository.sharedTicket(token: token)))
        } catch {
            let failure = AppError(error)
            state.fail(with: failure.code == "not_found" ? AppError(.failed, code: "not_found") : failure)
        }
    }

    /// Por qué no se ve el boleto.
    public var errorText: String? {
        guard let error = state.error else { return nil }
        return error.code == "not_found"
            ? "Este enlace ya no abre: venció, se canceló o el evento ya terminó."
            : error.message
    }

    /// Se puede guardar: el boleto está activo y todavía no está en mis boletos.
    public var canSave: Bool {
        guard let content = state.value else { return false }
        return content.isActive && !isSaved && !isSaving
    }

    /// «Guardar en mis boletos». Sin sesión, primero «Iniciar sesión».
    public func save() async {
        guard canSave else { return }
        guard session.isSignedIn else {
            continuation = .waitingForSignIn
            sheet = .signIn
            return
        }
        continuation = nil
        let generation = session.generation
        isSaving = true
        defer { isSaving = false }
        do {
            _ = try await repository.claimSharedTicket(token: token)
            guard session.generation == generation else { return }
            saved = generation
            notice = nil
            changes.record()
        } catch {
            guard session.generation == generation else { return }
            let failure = AppError(error)
            notice = failure.code == "not_found"
                ? "Este boleto ya se guardó en otra cuenta, o el enlace ya no abre."
                : failure.message
        }
    }

    /// La app avisa si la cuenta está lista (sesión, perfil completo, sin hojas encima). Si «Guardar» esperaba a
    /// que entrara con esta sesión, se guarda ahora.
    public func accountReadinessChanged(_ isReady: Bool) async {
        isAccountReady = isReady
        guard case .signedIn(let generation) = continuation else { return }
        guard session.isSignedIn, session.generation == generation else {
            // Salió o cambió de cuenta antes de quedar lista: ya no se guarda solo.
            continuation = nil
            return
        }
        guard isReady, sheet == nil else { return }
        await save()
    }
}

/// Un boleto compartido, ya en textos.
public struct SharedTicketContent: Equatable, Sendable {
    public let title: String
    /// «Boleto» o «Pase».
    public let kind: String
    public let date: String?
    public let time: String?
    /// «Daniel, Ana y Mateo».
    public let holders: String?
    /// El código firmado: la pantalla lo dibuja como QR.
    public let code: String
    public let isActive: Bool
    /// «Este boleto se anuló: ya no sirve para entrar.», si no está activo.
    public let status: String?
    /// «El enlace abre hasta el …».
    public let expires: String

    init(_ ticket: SharedTicket) {
        title = ticket.event.title.localized
        kind = ticket.kind == .pass ? "Pase" : "Boleto"
        date = Fmt.eventDays(ticket.event)
        time = ticket.sessionStartsAt.map { "Función de las \(Fmt.time($0))" }
        holders = ticket.holderNames.isEmpty ? nil : Fmt.names(ticket.holderNames)
        code = ticket.code
        isActive = ticket.status == .active
        status = isActive ? nil : "Este boleto se anuló: ya no sirve para entrar."
        expires = Fmt.sentence("El enlace abre hasta el \(Fmt.dayAndTimeInSentence(ticket.expiresAt))")
    }
}
