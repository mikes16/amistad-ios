import AmistadCore
import Foundation
import Observation

/// La parte de registro del detalle de un evento, al pie: precio, cupo y «Registrarme», o «Ya estás
/// registrado» con la entrada a mi registro.
///
/// Registrarse pide cuenta. Sin sesión, «Registrarme» abre «Entrar» (`sheet == .signIn`) y, ya con sesión y
/// el perfil completo, sigue solo al registro (`continueAfterSignIn()`). Las hojas las presenta la app, que
/// es la que sabe de «Entrar» y de «Completar perfil».
@MainActor
@Observable
public final class RegistrationBarViewModel {
    /// La hoja que pide abrir.
    public enum Sheet: String, Identifiable, Sendable {
        case signIn, register

        public var id: String { rawValue }
    }

    /// Qué se puede hacer ahora con el registro del evento.
    public enum Status: Equatable, Sendable {
        /// «Registrarme».
        case open
        /// Todavía no abre: cuándo abre.
        case opensLater(String)
        case closed
        /// Ya no hay lugares.
        case full
        /// Ya tengo un registro a este evento: «Ver mi registro» y «Registrar a alguien más».
        case registered(MyRegistration, text: String)
    }

    public let event: Event
    /// La hoja abierta; la app la presenta y la vuelve `nil` al cerrarse.
    public var sheet: Sheet? {
        didSet {
            // Cerró «Entrar» sin entrar: ya no se sigue al registro si después entra por otro lado.
            if sheet == nil, !session.isSignedIn { continuesAfterSignIn = false }
        }
    }

    /// Mi registro a este evento, y de qué sesión es.
    private var loaded: (registration: MyRegistration?, generation: Int)?
    /// Tocó «Registrarme» sin sesión: al entrar, sigue al registro.
    private var continuesAfterSignIn = false
    private let registrations: any MyRegistrationsRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let isEnabled: @MainActor () -> Bool
    private let now: @Sendable () -> Date

    /// - Parameters:
    ///   - registrations: para saber si ya estoy registrado (mis registros próximos).
    ///   - isEnabled: si el registro está encendido en la configuración remota (`features.registration`).
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        event: Event,
        registrations: any MyRegistrationsRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        isEnabled: @escaping @MainActor () -> Bool = { true },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.event = event
        self.registrations = registrations
        self.session = session
        self.changes = changes
        self.isEnabled = isEnabled
        self.now = now
    }

    /// Si el detalle muestra la barra: el evento tiene registro, no se canceló y el registro está encendido.
    public var isVisible: Bool {
        isEnabled() && event.rules.registration.enabled && !event.isCancelled
    }

    /// Cambia al entrar o salir y cada vez que me registro o cancelo: la barra vuelve a cargar.
    public var reloadKey: [Int] { [session.generation, changes.version] }

    /// «$250 por persona» o «Sin costo». `nil` si no hay un precio vigente.
    public var price: String? {
        if event.rules.payment.isFree { return "Sin costo" }
        guard let tier = event.rules.pricing.currentTier else { return nil }
        return tier.amount == 0 ? "Sin costo" : "\(Fmt.money(tier.amount)) por persona"
    }

    /// La etiqueta del precio: la del evento («Preventa») o la de la etapa vigente («Anticipado»).
    public var priceNote: String? {
        if let badge = event.rules.pricing.badge?.localized, !badge.isEmpty { return badge }
        guard !event.rules.payment.isFree, let tier = event.rules.pricing.currentTier else { return nil }
        let label = tier.label.localized
        return label.isEmpty ? nil : label
    }

    /// «Quedan 8 lugares», si el evento tiene cupo y está abierto.
    public var places: String? {
        guard status == .open, let available = event.rules.registration.available, available > 0 else { return nil }
        return Fmt.placesLeft(available)
    }

    public var status: Status {
        if let registration = myRegistration {
            return .registered(registration, text: Self.text(for: registration))
        }
        let rules = event.rules.registration
        guard rules.open else {
            if let opensAt = rules.opensAt, opensAt > now() {
                return .opensLater("Abre el \(Fmt.dayAndTimeInSentence(opensAt))")
            }
            return .closed
        }
        if let available = rules.available, available <= 0 {
            return .full
        }
        if !event.sessions.isEmpty {
            let sessions = event.upcomingSessions(now: now())
            if sessions.isEmpty { return .closed }
            if sessions.allSatisfy({ $0.availability == .full }) { return .full }
        }
        return .open
    }

    /// Busca si ya estoy registrado. Sin sesión no hay nada que buscar.
    public func load() async {
        guard session.isSignedIn else {
            loaded = nil
            return
        }
        let generation = session.generation
        let version = changes.version
        guard let mine = try? await registrations.registrations(.upcoming) else { return }
        // De otra sesión, o pedida antes de registrarme o cancelar: ya viene lo nuevo.
        guard session.generation == generation, changes.version == version else { return }
        let active: Set<RegistrationStatus> = [.confirmed, .pendingPayment, .waitlisted]
        loaded = (mine.first { $0.event.id == event.id && active.contains($0.status) }, generation)
    }

    /// «Registrarme» o «Registrar a alguien más». Sin sesión, primero «Entrar».
    public func register() {
        if session.isSignedIn {
            sheet = .register
        } else {
            continuesAfterSignIn = true
            sheet = .signIn
        }
    }

    /// La app avisa que ya hay sesión, el perfil está completo y no hay hojas abiertas: si «Registrarme»
    /// esperaba a que entrara, sigue al registro.
    public func continueAfterSignIn() {
        guard continuesAfterSignIn, session.isSignedIn, sheet == nil else { return }
        continuesAfterSignIn = false
        sheet = .register
    }

    // MARK: - Privado

    /// Mi registro, si es de la sesión de ahora.
    private var myRegistration: MyRegistration? {
        guard session.isSignedIn, let loaded, loaded.generation == session.generation else { return nil }
        return loaded.registration
    }

    private static func text(for registration: MyRegistration) -> String {
        switch registration.status {
        case .pendingPayment where registration.balanceDue > 0:
            return "Tu lugar está apartado: falta pagar \(Fmt.money(registration.balanceDue))"
        case .pendingPayment:
            return "Tu lugar está apartado"
        case .waitlisted:
            return "Estás en la lista de espera"
        default:
            return "Ya estás registrado"
        }
    }
}
