import AmistadCore
import Foundation
import Observation

/// Un boleto que alguien compartió, abierto desde su enlace (`/boleto/<token>`): se ve sin cuenta y se puede
/// guardar en mis boletos.
///
/// Guardarlo pide cuenta, no el perfil completo: sin sesión, «Guardar en mis boletos» abre «Iniciar sesión»
/// (`sheet == .signIn`) y, en cuanto se cierra con sesión (`signInClosed()`), se guarda solo. Un enlace se guarda
/// en una sola cuenta: si ya se guardó (`claimed`), o con sesión el mismo código ya es uno de mis boletos, se dice
/// de entrada y no se ofrece guardar. Lo guardado queda también en el teléfono, para abrirlo sin señal.
@MainActor
@Observable
public final class SharedTicketViewModel {
    /// La hoja que pide abrir.
    public enum Sheet: String, Identifiable, Sendable {
        case signIn

        public var id: String { rawValue }
    }

    /// Qué es este boleto para mi cuenta.
    public enum Standing: Equatable, Sendable {
        /// Se puede guardar.
        case available
        /// Ya se guardó en una cuenta (no en la mía, que se sepa).
        case claimedElsewhere
        /// Ya está en mis boletos: lo guardé de un enlace.
        case inMyTickets
        /// Es un boleto de mi familia: quien compartió soy yo.
        case mine
    }

    public private(set) var state: ViewState<SharedTicketContent> = .loading
    public private(set) var isSaving = false
    /// Lo que se le dice a la persona si no se pudo guardar.
    public var notice: String?
    /// La hoja abierta; la app la presenta y la vuelve `nil` al cerrarse.
    public var sheet: Sheet?

    private let token: String
    private let repository: any TicketsRepository
    private let offline: OfflineTickets
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let now: @Sendable () -> Date
    /// La sesión con la que se guardó.
    private var saved: Int?
    /// Lo que se supo con mis boletos, y con qué sesión.
    private var known: (standing: Standing, generation: Int)?
    /// «Guardar» abrió «Iniciar sesión»: al cerrarse con sesión, se guarda.
    private var waitingForSignIn = false
    /// «Iniciar sesión» desde un enlace ya guardado: al cerrarse con sesión, se revisa si es de mi cuenta.
    private var checkingAfterSignIn = false

    /// - Parameter token: el token del enlace. Solo se usa para pedir el boleto y guardarlo; no se muestra.
    public init(
        token: String,
        repository: any TicketsRepository,
        offline: OfflineTickets,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.token = token
        self.repository = repository
        self.offline = offline
        self.session = session
        self.changes = changes
        self.now = now
    }

    /// Pide el boleto del enlace (es público) y, con sesión, si ya es uno de mis boletos.
    public func load() async {
        state.startLoading()
        do {
            let ticket = try await repository.sharedTicket(token: token)
            state = .loaded(SharedTicketContent(ticket))
            await checkMyTickets()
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

    /// Qué es este boleto para la cuenta de ahora. Lo que se supo con otra sesión no cuenta.
    public var standing: Standing {
        if let saved, saved == session.generation { return .inMyTickets }
        if session.isSignedIn, let known, known.generation == session.generation { return known.standing }
        return state.value?.claimed == true ? .claimedElsewhere : .available
    }

    /// Ya quedó en mis boletos (con la sesión de ahora).
    public var isSaved: Bool { standing == .inMyTickets }

    /// Lo que se dice en lugar de «Guardar», si no se puede guardar.
    public var standingText: String? {
        switch standing {
        case .available: nil
        case .claimedElsewhere: session.isSignedIn
            ? "Este boleto ya se guardó en otra cuenta: solo se puede guardar una vez."
            : "Este pase ya se guardó en una cuenta. Si es la tuya, inicia sesión para verlo en tus boletos."
        case .inMyTickets: "Guardado en tus boletos: abre sin internet."
        case .mine: "Este pase es tuyo. Manda el enlace a quien lo va a usar."
        }
    }

    /// Se puede guardar: el boleto está activo y no está en ninguna cuenta.
    public var canSave: Bool {
        guard let content = state.value else { return false }
        return content.isActive && standing == .available && !isSaving
    }

    /// «Guardar en mis boletos». Sin sesión, primero «Iniciar sesión».
    public func save() async {
        guard canSave else { return }
        guard session.isSignedIn else {
            waitingForSignIn = true
            sheet = .signIn
            return
        }
        waitingForSignIn = false
        let generation = session.generation
        isSaving = true
        defer { isSaving = false }
        do {
            let ticket = try await repository.claimSharedTicket(token: token)
            guard session.generation == generation else { return }
            saved = generation
            notice = nil
            changes.record()
            // Para abrirlo sin señal, aunque no se abra «Mis boletos».
            await offline.add(ticket, at: now(), generation: generation)
        } catch {
            guard session.generation == generation else { return }
            let failure = AppError(error)
            notice = failure.code == "not_found"
                ? "Este boleto ya se guardó en otra cuenta, o el enlace ya no abre."
                : failure.message
        }
    }

    /// «Iniciar sesión», sin sesión, con un enlace que ya se guardó en una cuenta: quien lo guardó puede entrar y
    /// verlo.
    public var canSignIn: Bool {
        !session.isSignedIn && standing == .claimedElsewhere
    }

    public func signIn() {
        guard canSignIn else { return }
        checkingAfterSignIn = true
        sheet = .signIn
    }

    /// Se cerró «Iniciar sesión». Con sesión, se revisa si el boleto ya es mío y, si la hoja se abrió para guardar,
    /// se guarda ahora (guardar no pide el perfil completo). Si no entró, o salió mientras se revisaba, no se
    /// guarda ni se vuelve a abrir la hoja.
    public func signInClosed() async {
        guard sheet == nil, waitingForSignIn || checkingAfterSignIn else { return }
        let shouldSave = waitingForSignIn
        waitingForSignIn = false
        checkingAfterSignIn = false
        await checkMyTickets()
        // Sin sesión (no entró, o salió mientras se revisaba) no se guarda ni se vuelve a abrir la hoja.
        guard shouldSave, session.isSignedIn else { return }
        await save()
    }

    /// Con sesión, busca el código entre mis boletos: si ya está (guardado de un enlace, o de mi familia), no se
    /// ofrece guardar. Si no se pudo saber, queda lo que dice el enlace (`claimed`).
    private func checkMyTickets() async {
        guard session.isSignedIn, let code = state.value?.code else { return }
        // Lo que se sepa queda con la sesión con que se pidió: con otra, `standing` no lo usa.
        let generation = session.generation
        guard let mine = try? await repository.tickets(includePast: true) else { return }
        let found = mine.first { $0.code == code }
        let standing: Standing = switch found {
        case .some(let ticket): ticket.shared ? .inMyTickets : .mine
        case .none: state.value?.claimed == true ? .claimedElsewhere : .available
        }
        known = (standing, generation)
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
    /// Ya se guardó en una cuenta.
    public let claimed: Bool
    /// «El enlace abre hasta el …».
    public let expires: String

    init(_ ticket: SharedTicket) {
        title = ticket.event.title.localized
        kind = ticket.kind == .pass ? "Pase" : "Boleto"
        date = Fmt.eventDays(ticket.event)
        time = ticket.sessionStartsAt.map(Fmt.session)
        holders = ticket.holderNames.isEmpty ? nil : Fmt.names(ticket.holderNames)
        code = ticket.code
        isActive = ticket.status == .active && !ticket.event.cancelled
        status = switch ticket.status {
        case .active: ticket.event.cancelled ? "Este evento se canceló." : nil
        case .void: "Este boleto se anuló: ya no sirve para entrar."
        case .unknown: "No pudimos confirmar este boleto."
        }
        claimed = ticket.claimed
        expires = Fmt.sentence("El enlace abre hasta el \(Fmt.dayAndTimeInSentence(ticket.expiresAt))")
    }
}
