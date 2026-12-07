import AmistadCore
import Foundation
import Observation

/// La parte de registro del detalle de un evento, al pie: precio, cupo y «Registrarme», o «Ya estás
/// registrado» con la entrada a mi registro.
///
/// Registrarse pide cuenta. Sin sesión, «Registrarme» abre «Entrar» (`sheet == .signIn`). Si entra, la app avisa
/// cuando la cuenta queda lista (`accountReadinessChanged(_:)`: perfil completo y sin hojas encima) y, con mis
/// registros ya cargados, sigue sola al registro, salvo que ya tenga lugar o el registro ya no se pueda. Las
/// hojas las presenta la app, que es la que sabe de «Entrar» y de «Completar perfil».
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
        /// El registro está abierto, pero no hay forma de pagar desde la app: por qué y qué hacer.
        case notInApp(String)
        /// Ya tengo un registro a este evento: «Ver mi registro» (y «Registrar a alguien más», si se puede).
        case registered(MyRegistration, text: String)
    }

    /// El evento. Si vuelve a cargar con otros datos (cupo, funciones), la app los pasa con `update(_:)`.
    public private(set) var event: Event
    /// La hoja abierta; la app la presenta y la vuelve `nil` al cerrarse.
    public var sheet: Sheet? {
        didSet {
            guard sheet == nil, continuation == .waitingForSignIn else { return }
            // Se cerró «Entrar»: si entró, sigue cuando la cuenta quede lista con esta misma sesión; si no,
            // ya no se sigue aunque después entre por otro lado.
            continuation = session.isSignedIn ? .signedIn(generation: session.generation) : nil
        }
    }

    /// Mis registros próximos y mi familia, y de qué sesión son. La familia es `nil` si no se pudo traer.
    private var loaded: (registrations: [MyRegistration], family: [FamilyMember]?, generation: Int)?
    /// «Registrarme» sin sesión: lo que falta para seguir solo al registro.
    private var continuation: Continuation?
    /// La app dijo que la cuenta está lista (sesión, perfil completo, sin hojas encima).
    private var isAccountReady = false
    private let registrations: any MyRegistrationsRepository
    private let familyMembers: any FamilyMembersRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let isEnabled: @MainActor () -> Bool
    private let cardAvailable: Bool
    private let now: @Sendable () -> Date

    private enum Continuation: Equatable {
        /// Tocó «Registrarme» sin sesión y «Entrar» sigue abierta.
        case waitingForSignIn
        /// Entró con esta sesión; falta que la cuenta quede lista y que carguen mis registros.
        case signedIn(generation: Int)
    }

    /// - Parameters:
    ///   - registrations: para saber si ya estoy registrado y quién de mi familia ya tiene lugar (mis
    ///     registros próximos).
    ///   - family: mi familia, para ofrecer «Registrar a alguien más» solo si queda alguien sin lugar.
    ///   - isEnabled: si el registro está encendido en la configuración remota (`features.registration`).
    ///   - cardAvailable: si la app puede cobrar con tarjeta (tiene llave publicable).
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        event: Event,
        registrations: any MyRegistrationsRepository,
        family: any FamilyMembersRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        isEnabled: @escaping @MainActor () -> Bool = { true },
        cardAvailable: Bool = false,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.event = event
        self.registrations = registrations
        familyMembers = family
        self.session = session
        self.changes = changes
        self.isEnabled = isEnabled
        self.cardAvailable = cardAvailable
        self.now = now
    }

    /// El evento volvió a cargar: la barra sigue (con su hoja y lo que esperaba) y se pinta con lo nuevo.
    public func update(_ event: Event) {
        guard event.id == self.event.id else { return }
        self.event = event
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
        return availability
    }

    /// «Registrar a alguien más»: ya tengo registro, el registro se puede hacer desde la app (lo mismo que pide
    /// «Registrarme») y alguien de mi familia todavía no tiene lugar.
    public var canRegisterSomeoneElse: Bool {
        guard case .registered = status, availability == .open, let family = current?.family else { return false }
        let mine = current?.registrations ?? []
        let people = family.map(\.personId)
        if event.sessions.isEmpty {
            let taken = mine.peopleWithPlace(eventId: event.id, sessionId: nil)
            return people.contains { !taken.contains($0) }
        }
        return event.upcomingSessions(now: now()).contains { session in
            guard session.availability != .full else { return false }
            let taken = mine.peopleWithPlace(eventId: event.id, sessionId: session.id)
            return people.contains { !taken.contains($0) }
        }
    }

    /// Busca mis registros y mi familia. Sin sesión no hay nada que buscar.
    public func load() async {
        guard session.isSignedIn else {
            loaded = nil
            return
        }
        let generation = session.generation
        let version = changes.version
        if case .signedIn(let signedIn) = continuation, signedIn != generation {
            // Salió o cambió de cuenta antes de quedar lista (cada entrada y cada salida cambian la generación):
            // ya no se sigue al registro.
            continuation = nil
        }
        async let upcoming = registrations.registrations(.upcoming)
        async let members = try? familyMembers.family()
        guard let mine = try? await upcoming else {
            // Sin mis registros no se sabe si ya tengo lugar: no se sigue solo al registro, ni ahora ni cuando
            // otra carga funcione más tarde. La persona ve «Registrarme» y decide.
            if session.generation == generation, case .signedIn = continuation { continuation = nil }
            return
        }
        let family = await members
        // De otra sesión, o pedida antes de registrarme o cancelar: ya viene lo nuevo.
        guard session.generation == generation, changes.version == version else { return }
        loaded = (mine, family, generation)
        continueIfReady()
    }

    /// «Registrarme» o «Registrar a alguien más». Sin sesión, primero «Entrar».
    public func register() {
        if session.isSignedIn {
            // Lo pidió ella misma: ya no hay nada que seguir después.
            continuation = nil
            sheet = .register
        } else {
            continuation = .waitingForSignIn
            sheet = .signIn
        }
    }

    /// La app avisa si la cuenta está lista: con sesión, el perfil completo y ninguna hoja encima. Si
    /// «Registrarme» esperaba a que entrara con esta sesión, sigue al registro en cuanto mis registros carguen.
    public func accountReadinessChanged(_ isReady: Bool) {
        isAccountReady = isReady
        continueIfReady()
    }

    // MARK: - Privado

    /// Lo cargado, si es de la sesión de ahora.
    private var current: (registrations: [MyRegistration], family: [FamilyMember]?, generation: Int)? {
        guard session.isSignedIn, let loaded, loaded.generation == session.generation else { return nil }
        return loaded
    }

    /// Mi registro a este evento, si es de la sesión de ahora.
    private var myRegistration: MyRegistration? {
        let active: Set<RegistrationStatus> = [.confirmed, .pendingPayment, .waitlisted]
        return current?.registrations.first { $0.event.id == event.id && active.contains($0.status) }
    }

    /// Lo que se puede hacer con el registro del evento, sin contar mis registros.
    private var availability: Status {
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
        if let block = event.rules.inAppPaymentBlock(cardAvailable: cardAvailable, now: now()) {
            return .notInApp(Self.text(for: block))
        }
        return .open
    }

    /// Sigue al registro si todo está listo: entró, la cuenta está lista, no hay hoja abierta y mis registros ya
    /// cargaron con esta sesión (si cambió antes, `load()` ya soltó la marca). Si ya tengo lugar o el registro ya
    /// no se puede, no abre nada: la barra lo dice.
    private func continueIfReady() {
        guard case .signedIn = continuation, isAccountReady, sheet == nil, current != nil else { return }
        continuation = nil
        if status == .open {
            sheet = .register
        }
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

    static func text(for block: InAppPaymentBlock) -> String {
        switch block {
        case .payAtChurch:
            return "Este evento se paga en la iglesia. Regístrate en taquilla."
        case .payLaterClosed:
            return "Ya no se pueden apartar lugares. Regístrate y paga en taquilla."
        case .needsCard:
            return "El pago con tarjeta todavía no está disponible. Regístrate en taquilla."
        }
    }
}
