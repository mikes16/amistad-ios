import AmistadCore
import Foundation
import Observation

/// «¿Eres tú?»: una invitación a unirme a una familia, abierta desde su enlace. Dice quién me invita y con qué nombre
/// me dio de alta, explica qué pasa al aceptar y acepta.
///
/// La vista previa es pública: se ve sin sesión. Aceptar pide cuenta: sin sesión, «Sí, soy yo» abre «Entrar»
/// (`sheet == .signIn`); si entra, la app avisa cuando la cuenta queda lista (`accountReadinessChanged(_:)`: perfil
/// completo y sin hojas encima) y sigue sola a la confirmación (`isConfirming`). La marca de «seguir» se suelta si se
/// cierra «Entrar» sin entrar, si la sesión se cierra o cambia antes de quedar lista y si algo falla (la invitación ya
/// no sirve, o la función está apagada). Las hojas las presenta la app, que es la que sabe de «Entrar».
///
/// Aceptar: mi cuenta toma el lugar de la persona invitada en esa familia (`family-merge.ts`). Cada respuesta de la
/// API tiene su texto (`AlreadyInFamily`, `AlreadyRegistered`, `InvitationExpired`). Al unirme avisa a
/// `FamilyChanges` y a `RegistrationChanges`: mis registros, mis boletos y lo guardado sin señal se vuelven a pedir.
/// El token vive solo mientras está la pantalla: no se guarda.
@MainActor
@Observable
public final class InvitationViewModel {
    /// La hoja que pide abrir.
    public enum Sheet: String, Identifiable, Sendable {
        case signIn

        public var id: String { rawValue }
    }

    /// A dónde lleva lo que se ofrece después de aceptar.
    public enum Action: Equatable, Sendable {
        /// «Ver mi familia».
        case openFamily
        /// «Ver mis eventos».
        case openMyEvents
    }

    /// Lo que pasó al aceptar.
    public enum Outcome: Equatable, Sendable {
        /// Ya estoy en la familia: quiénes la forman («Daniel Ramírez, Ana Torres, Mateo y Emma»).
        case joined(members: String)
        /// Un intento anterior sí unió mi cuenta, pero su respuesta no llegó: «Ya eres parte de la familia».
        case joinedBefore(members: String)
        /// La API no dejó: por qué (su texto) y qué hacer.
        case refused(title: String, message: String, action: Action?)
    }

    /// La invitación. `.empty`: ya no se puede aceptar (venció, se canceló o ya se usó; la API no dice cuál).
    public private(set) var state: ViewState<InvitationPreview> = .loading
    /// Unirse a una familia está apagado (`features.familySharing`).
    public private(set) var isUnavailable = false
    /// La confirmación antes de aceptar; la vista la presenta y la vuelve `false` al cerrarse.
    public var isConfirming = false
    /// La hoja abierta; la app la presenta y la vuelve `nil` al cerrarse.
    public var sheet: Sheet? {
        didSet {
            guard sheet == nil, continuation == .waitingForSignIn else { return }
            // Se cerró «Entrar»: sigue cuando la cuenta quede lista con la sesión de ahora (ya, si la app avisó antes
            // de cerrarse la hoja). Si no entró, entrar después (por otro lado) es otra sesión, y ya no se sigue.
            continuation = .signInClosed(generation: session.generation)
            continueIfReady()
        }
    }
    public private(set) var isAccepting = false
    public private(set) var outcome: Outcome?
    /// No se pudo aceptar por la red o la sesión: se puede reintentar.
    public private(set) var problem: String?
    /// No llegó la vista previa pedida con la sesión de ahora y se ve una anterior (sin cuántos registros se
    /// comparten): «Sí, soy yo» no sigue hasta que llegue. Se ofrece reintentar (`load()`).
    public private(set) var previewProblem: String?

    private let token: String
    private let repository: any FamilyRepository
    private let session: any SessionStatus
    private let changes: any FamilyChanges
    private let registrationChanges: any RegistrationChanges
    private var continuation: Continuation?
    private var isAccountReady = false
    /// La sesión con que llegó la vista previa que se ve (`nil`: sin sesión). Con sesión trae cuántos registros se
    /// comparten (`registrationsToShare`): la confirmación espera a la de la sesión de ahora.
    private var previewGeneration: Int?
    /// La sesión con que se está pidiendo la vista previa (`nil`: ninguna en camino con sesión).
    private var requestedGeneration: Int?
    /// Un intento de aceptar se quedó sin respuesta (sin conexión, o una respuesta que no se entendió): la API pudo
    /// haber unido mi cuenta.
    private var answerLost = false
    /// Aceptar con su `Idempotency-Key`: el reintento tras una falla sin respuesta contesta lo mismo.
    private let mutations: FamilyMutations

    private enum Continuation: Equatable {
        /// Tocó «Sí, soy yo» sin sesión y «Entrar» sigue abierta.
        case waitingForSignIn
        /// Se cerró «Entrar» con esta sesión; falta que la cuenta quede lista con ella.
        case signInClosed(generation: Int)
        /// Tocó «Sí, soy yo» con esta sesión, pero la vista previa que se ve no es de ella: falta que llegue.
        case waitingForPreview(generation: Int)
    }

    /// - Parameters:
    ///   - token: el del enlace.
    ///   - changes: se avisa al unirme a la familia.
    ///   - registrationChanges: se avisa al unirme: cambia de quién son los registros y los boletos.
    ///   - mutations: las llaves de idempotencia de la familia, las mismas de las otras pantallas.
    public init(
        token: String,
        repository: any FamilyRepository,
        session: any SessionStatus,
        changes: any FamilyChanges,
        registrationChanges: any RegistrationChanges,
        mutations: FamilyMutations = FamilyMutations()
    ) {
        self.mutations = mutations
        self.token = token
        self.repository = repository
        self.session = session
        self.changes = changes
        self.registrationChanges = registrationChanges
    }

    // MARK: - Lo que se muestra

    /// «Daniel te agregó a su familia».
    public var title: String {
        guard let preview = state.value else { return "Invitación a una familia" }
        let inviter = FamilyText.firstName(preview.inviterName)
        return inviter.isEmpty ? "Te agregaron a una familia" : "\(inviter) te agregó a su familia"
    }

    /// «¿Eres Ana Torres?».
    public var question: String? {
        state.value.flatMap { $0.invitedName.isEmpty ? nil : "¿Eres \($0.invitedName)?" }
    }

    /// Qué pasa con mi nombre: el de mi perfil se queda; solo sin uno, el que me puso la familia pasa a ser el mío (la
    /// API: «mi nombre de perfil, si ya tenía uno, no cambia»).
    public var nameNote: String? {
        guard let preview = state.value, !preview.invitedName.isEmpty else { return nil }
        let family = preview.inviterName.isEmpty ? "esa familia" : "la familia de \(preview.inviterName)"
        return "Tu cuenta toma el lugar de «\(preview.invitedName)» en \(family). El nombre de tu perfil se queda como está; "
            + "si todavía no tienes uno, «\(preview.invitedName)» pasa a ser tu nombre en «Mi cuenta», tus registros y tus solicitudes."
    }

    /// Con sesión, cuántos de mis registros vigentes pasarían a verse en esa familia: «3 registros vigentes tuyos
    /// pasan a verse en la familia de Daniel Ramírez.». Sin sesión (la API no lo dice) o sin registros, nada.
    public var registrationsNote: String? {
        guard let preview = state.value, let count = preview.registrationsToShare, count > 0 else { return nil }
        let family = preview.inviterName.isEmpty ? "esa familia" : "la familia de \(preview.inviterName)"
        return count == 1
            ? "1 registro vigente tuyo pasa a verse en \(family)."
            : "\(count) registros vigentes tuyos pasan a verse en \(family)."
    }

    /// La vista previa se vuelve a pedir al entrar o salir: con sesión, la API dice cuántos registros se comparten.
    public var previewKey: Int { session.generation }

    /// Lo que se comparte con la familia al aceptar (lo que dice `family-merge.ts`).
    public static let shared = [
        "Tus registros, tus lugares en lista de espera y tus boletos pasan a la familia: los otros adultos también los ven.",
        "Ves los registros y boletos de la familia y puedes inscribir a todos.",
    ]

    /// Lo que se queda solo mío.
    public static let own = [
        "Tu correo, tu idioma, tus avisos y el nombre de tu perfil.",
        "Tus solicitudes a grupos.",
        "Tu celular y tu fecha de nacimiento solo se usan si la familia no los tenía.",
    ]

    /// La regla de la API para aceptar, y a quién se avisa.
    public static let footnote = "Para aceptar, tu cuenta no puede tener a otros familiares agregados. Avisamos a los adultos de la familia."

    /// «La invitación vence el sábado 12 de diciembre.».
    public var expiry: String? {
        state.value.map { "La invitación vence el \(FamilyText.dayInSentence($0.expiresAt))." }
    }

    /// Se ofrece «Sí, soy yo. Unirme».
    public var canAccept: Bool {
        state.value != nil && !isUnavailable && outcome == nil && !isAccepting
    }

    /// Tocó «Sí, soy yo» y la vista previa de esta sesión viene en camino: el botón se ve cargando. Si no llega, se ve
    /// `previewProblem`.
    public var isWaitingForPreview: Bool {
        guard case .waitingForPreview(let generation) = continuation else { return false }
        return generation == session.generation && previewProblem == nil
    }

    // MARK: - Cargar

    /// La vista previa. Pública: no depende de la sesión, pero con sesión trae cuántos registros se comparten. La de
    /// una sesión que ya no es la de ahora no se muestra.
    public func load() async {
        let generation = currentGeneration
        if let generation { requestedGeneration = generation }
        defer { if requestedGeneration == generation { requestedGeneration = nil } }
        previewProblem = nil
        state.startLoading()
        do {
            let preview = try await repository.invitation(token: token)
            guard currentGeneration == generation else { return }
            if let preview {
                state = .loaded(preview)
            } else {
                state = .empty
            }
            previewGeneration = generation
            // Si «Sí, soy yo» esperaba la vista previa de esta sesión, sigue a la confirmación.
            continueIfReady()
        } catch {
            // Cancelada (se fue de la pantalla): al volver se pide de nuevo.
            guard !isCancellation(error), currentGeneration == generation else { return }
            let appError = AppError(error)
            if appError.code == "feature_disabled" {
                isUnavailable = true
                state = .empty
            } else {
                state.fail(with: error)
                // Se quedó la de antes (sin sesión, o de otra): sin la de esta sesión, «Sí, soy yo» no sigue.
                if generation != nil, state.value != nil, previewGeneration != generation {
                    previewProblem = Sentences.join("No pudimos revisar la invitación con tu cuenta.", appError.message)
                }
            }
        }
    }

    /// La sesión de ahora, o `nil` sin sesión.
    private var currentGeneration: Int? {
        session.isSignedIn ? session.generation : nil
    }

    // MARK: - Aceptar

    /// «Sí, soy yo. Unirme»: con sesión, la confirmación; sin ella, primero «Entrar». La confirmación dice cuántos de
    /// mis registros se comparten: sin la vista previa pedida con la sesión de ahora no se abre; se espera a que
    /// llegue (si no viene en camino, se vuelve a pedir) o se ve por qué no llegó, con reintento.
    public func requestAccept() {
        guard canAccept else { return }
        if session.isSignedIn {
            let generation = session.generation
            guard previewGeneration == generation else {
                continuation = .waitingForPreview(generation: generation)
                if requestedGeneration != generation {
                    Task { await load() }
                }
                return
            }
            // Lo pidió ella misma: ya no hay nada que seguir después.
            continuation = nil
            isConfirming = true
        } else {
            continuation = .waitingForSignIn
            sheet = .signIn
        }
    }

    /// La app avisa si la cuenta está lista: con sesión, el perfil completo y ninguna hoja encima. Si «Sí, soy yo»
    /// esperaba a que entrara con esta sesión, sigue a la confirmación.
    public func accountReadinessChanged(_ isReady: Bool) {
        isAccountReady = isReady
        continueIfReady()
    }

    /// Sigue a la confirmación si se cerró «Entrar», la cuenta está lista con la sesión de entonces y ya llegó la vista
    /// previa pedida con ella (la pantalla la vuelve a pedir al entrar: trae cuántos registros se comparten), sin
    /// importar en qué orden pasa; o si «Sí, soy yo» esperaba esa vista previa. Si la sesión cambió o ya no se puede
    /// aceptar, suelta la marca sin abrir nada.
    private func continueIfReady() {
        let generation: Int
        switch continuation {
        case .signInClosed(let closed) where isAccountReady: generation = closed
        case .waitingForPreview(let waiting): generation = waiting
        default: return
        }
        guard session.generation == generation, session.isSignedIn else {
            continuation = nil
            return
        }
        guard previewGeneration == generation else { return }
        continuation = nil
        guard canAccept else { return }
        isConfirming = true
    }

    /// Acepta, ya confirmado. Un segundo toque mientras va el primero no manda otro.
    public func accept() async {
        guard canAccept, session.isSignedIn else { return }
        let generation = session.generation
        isConfirming = false
        isAccepting = true
        problem = nil
        defer { isAccepting = false }
        do {
            let token = token
            let result = try await mutations.run(.accept(token: token), by: self) { [repository] key in
                try await repository.accept(token: token, idempotencyKey: key)
            }
            // Con otra sesión no se muestra: la nueva ve lo suyo al cargar.
            guard session.generation == generation else { return }
            switch result {
            case .joined(let family) where answerLost:
                // Aceptar otra vez (o repetir la llave) contesta la familia: el intento sin respuesta ya me unió.
                outcome = handle(result)
                outcome = .joinedBefore(members: Self.members(of: family))
            case .expired where answerLost:
                outcome = await afterLostAnswer(result, generation: generation)
            default:
                outcome = handle(result)
            }
        } catch {
            guard session.generation == generation else { return }
            let appError = AppError(error)
            if appError.code == "feature_disabled" {
                isUnavailable = true
            } else {
                // Sin conexión o una respuesta que no se entendió: la API pudo haber unido la cuenta. Con un código de
                // la API, contestó y no la unió.
                if appError.code == nil, appError.reason == .offline || appError.reason == .failed {
                    answerLost = true
                }
                problem = FamilyText.failure(appError, doing: "unir tu cuenta a la familia")
            }
        }
    }

    /// La invitación «ya se usó» después de un intento sin respuesta: lo más probable es que ese intento sí me unió
    /// (la API revisa «ya usada» antes que «ya eres de esta familia»). Mi familia y mis registros pudieron cambiar:
    /// se avisa a los dos y se pregunta por mi familia; si ya tiene a otros, ya soy parte. Si no, el texto de siempre.
    private func afterLostAnswer(_ result: AcceptOutcome, generation: Int) async -> Outcome? {
        changes.record()
        registrationChanges.record()
        let family = try? await repository.family()
        guard session.generation == generation else { return nil }
        if let family, family.members.count > 1 {
            return .joinedBefore(members: Self.members(of: family))
        }
        return handle(result)
    }

    /// «Daniel Ramírez, Ana Torres, Mateo y Emma».
    private static func members(of family: Family) -> String {
        FamilyText.names(family.members.map(\.name).filter { !$0.isEmpty })
    }

    private func handle(_ result: AcceptOutcome) -> Outcome {
        switch result {
        case .joined(let family):
            changes.record()
            registrationChanges.record()
            return .joined(members: Self.members(of: family))
        case .alreadyInFamily(let message):
            return .refused(
                title: "Ya estás en una familia",
                message: message.isEmpty ? "Tu cuenta ya pertenece a una familia." : message,
                action: .openFamily
            )
        case .alreadyRegistered(let message):
            return .refused(
                title: "Tienen lugar en el mismo evento",
                message: message.isEmpty
                    ? "Tú y la persona invitada tienen lugar (o esperan lugar) en el mismo evento. Cancela uno de los dos antes de aceptar."
                    : message,
                action: .openMyEvents
            )
        case .expired(let message):
            return .refused(
                title: "Esta invitación ya no sirve",
                message: message.isEmpty ? "La invitación venció, se canceló o ya se usó. Pide una nueva." : message,
                action: nil
            )
        }
    }
}
