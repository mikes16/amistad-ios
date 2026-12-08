import AmistadCore
import Foundation
import Observation

/// La parte de registro del detalle de un evento, al pie: precio, cupo y «Registrarme», o «Ya estás
/// registrado» con la entrada a mi registro; y la lista de espera: anotarme cuando no hay lugar, mi lugar en la
/// fila, el lugar que me ofrecen (con «Registrarme ahora») y salir de la lista.
///
/// Registrarse y anotarse piden cuenta. Sin sesión, «Registrarme» (o «Anotarme») abre «Entrar»
/// (`sheet == .signIn`). Si entra, la app avisa cuando la cuenta queda lista (`accountReadinessChanged(_:)`:
/// perfil completo y sin hojas encima) y, con mis registros ya cargados, sigue sola a lo que se pidió, salvo que
/// ya no se pueda. Las hojas las presenta la app, que es la que sabe de «Entrar» y de «Completar perfil».
@MainActor
@Observable
public final class RegistrationBarViewModel {
    /// La hoja que pide abrir.
    public enum Sheet: String, Identifiable, Sendable {
        case signIn, register
        /// «Anotarme en la lista de espera»: la hoja de `joinModel`.
        case joinWaitlist
        /// «Registrarme ahora» con el lugar ofrecido (`offer`).
        case acceptOffer

        public var id: String { rawValue }
    }

    /// La lista de espera, como se ve en la barra.
    public enum WaitlistState: Equatable, Sendable {
        /// No hay lugar y el evento tiene lista: «Anotarme en la lista de espera».
        case canJoin
        /// En la fila: «Estás en la lista de espera · vas en el lugar 3». Con «Salir de la lista».
        case waiting(String)
        /// Hay un lugar apartado para mi familia hasta una hora: «Registrarme ahora» y «Salir de la lista».
        case offered(String)
        /// Pasó la hora del lugar ofrecido (la API todavía no lo marca vencido). Con «Salir de la lista».
        case offerExpired(String)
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
            guard sheet == nil, case .waitingForSignIn(let next) = continuation else { return }
            // Se cerró «Entrar»: si entró, sigue cuando la cuenta quede lista con esta misma sesión (ya, si la app
            // avisó antes de cerrarse la hoja); si no, ya no se sigue aunque después entre por otro lado.
            continuation = session.isSignedIn ? .signedIn(generation: session.generation, next: next) : nil
            continueIfReady()
        }
    }

    /// La hoja de «Anotarme en la lista de espera», mientras está abierta.
    public private(set) var joinModel: WaitlistJoinViewModel?
    /// Algo que decir sobre la lista de espera (no se pudo salir).
    public var waitlistNotice: String?
    public private(set) var isLeavingWaitlist = false

    /// Mis registros próximos, mi familia y mis entradas en la lista de espera de este evento, y de qué sesión
    /// son. La familia es `nil` si no se pudo traer; las entradas, `nil` si no se pudieron traer (no se sabe).
    private var loaded: (registrations: [MyRegistration], family: [FamilyMember]?, entries: [WaitlistEntry]?, generation: Int)?
    /// Vuelve a cargar por algo de la barra (venció el lugar ofrecido).
    private var reloads = 0
    /// «Registrarme» sin sesión: lo que falta para seguir solo al registro.
    private var continuation: Continuation?
    /// La app dijo que la cuenta está lista (sesión, perfil completo, sin hojas encima).
    private var isAccountReady = false
    private let registrations: any MyRegistrationsRepository
    private let familyMembers: any FamilyMembersRepository
    private let session: any SessionStatus
    private let changes: any RegistrationChanges
    private let familyChanges: (any FamilyChanges)?
    private let waitlist: (any WaitlistRepository)?
    private let isEnabled: @MainActor () -> Bool
    private let cardAvailable: Bool
    private let now: @Sendable () -> Date

    private enum Continuation: Equatable {
        /// Tocó «Registrarme» (o «Anotarme») sin sesión y «Entrar» sigue abierta.
        case waitingForSignIn(next: Sheet)
        /// Entró con esta sesión; falta que la cuenta quede lista y que carguen mis registros.
        case signedIn(generation: Int, next: Sheet)
    }

    /// - Parameters:
    ///   - registrations: para saber si ya estoy registrado y quién de mi familia ya tiene lugar (mis
    ///     registros próximos).
    ///   - family: mi familia, para ofrecer «Registrar a alguien más» solo si queda alguien sin lugar.
    ///   - familyChanges: los cambios a mi familia: al agregar o quitar a alguien, la barra vuelve a cargar.
    ///   - waitlist: la lista de espera; sin ella, la barra no la ofrece.
    ///   - isEnabled: si el registro está encendido en la configuración remota (`features.registration`).
    ///   - cardAvailable: si la app puede cobrar con tarjeta (tiene llave publicable).
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        event: Event,
        registrations: any MyRegistrationsRepository,
        family: any FamilyMembersRepository,
        session: any SessionStatus,
        changes: any RegistrationChanges,
        familyChanges: (any FamilyChanges)? = nil,
        waitlist: (any WaitlistRepository)? = nil,
        isEnabled: @escaping @MainActor () -> Bool = { true },
        cardAvailable: Bool = false,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.event = event
        self.registrations = registrations
        familyMembers = family
        self.session = session
        self.changes = changes
        self.familyChanges = familyChanges
        self.waitlist = waitlist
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

    /// Cambia al entrar o salir, cada vez que me registro o cancelo y cada vez que cambia mi familia: la barra vuelve
    /// a cargar.
    public var reloadKey: [Int] { [session.generation, changes.version, familyChanges?.version ?? 0, reloads] }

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
        let familyVersion = familyChanges?.version
        if case .signedIn(let signedIn, _) = continuation, signedIn != generation {
            // Salió o cambió de cuenta antes de quedar lista (cada entrada y cada salida cambian la generación):
            // ya no se sigue al registro.
            continuation = nil
        }
        async let upcoming = registrations.registrations(.upcoming)
        async let members = try? familyMembers.family()
        async let waiting = waitlistEntries()
        guard let mine = try? await upcoming else {
            // Sin mis registros no se sabe si ya tengo lugar: no se sigue solo al registro, ni ahora ni cuando
            // otra carga funcione más tarde. La persona ve «Registrarme» y decide.
            if session.generation == generation, case .signedIn = continuation { continuation = nil }
            return
        }
        let family = await members
        let entries = await waiting
        // De otra sesión, o pedida antes de registrarme, cancelar o cambiar mi familia: ya viene lo nuevo.
        guard session.generation == generation, changes.version == version, familyChanges?.version == familyVersion else { return }
        loaded = (mine, family, entries, generation)
        continueIfReady()
    }

    /// Mis entradas vigentes en la lista de espera de este evento. `nil` si no se pudieron traer: entonces no se
    /// sabe si ya estoy en la lista (o si tengo un lugar ofrecido), y la barra no ofrece anotarse ni sigue sola.
    private func waitlistEntries() async -> [WaitlistEntry]? {
        guard let waitlist, event.rules.registration.waitlist else { return [] }
        return (try? await waitlist.entries(eventId: event.id))?.filter { $0.eventId == event.id && $0.isActive }
    }

    /// «Registrarme» o «Registrar a alguien más». Sin sesión, primero «Entrar».
    public func register() {
        if session.isSignedIn {
            // Lo pidió ella misma: ya no hay nada que seguir después.
            continuation = nil
            sheet = .register
        } else {
            continuation = .waitingForSignIn(next: .register)
            sheet = .signIn
        }
    }

    // MARK: - Lista de espera

    /// La lista de espera en la barra. `nil` si no aplica: sin lista, con el registro apagado o cerrado, o con
    /// lugar para mí.
    public var waitlistState: WaitlistState? {
        guard isVisible, event.rules.registration.waitlist, waitlist != nil else { return nil }
        if let entry = currentEntry {
            let session = sessionName(entry)
            switch entry.status {
            case .offered:
                guard let until = entry.offerExpiresAt, entry.offerIsOpen(at: now()) else {
                    return .offerExpired(Fmt.sentence("Venció el lugar que te apartamos de la lista de espera\(session)"))
                }
                return .offered(Fmt.sentence("Tienes \(Self.places(entry.partySize, set: true))\(session) hasta el \(Fmt.dayAndTimeInSentence(until))"))
            case .waiting:
                let place = entry.position.map { " · vas en el lugar \($0)" } ?? ""
                return .waiting("Estás en la lista de espera\(session)\(place)")
            case .accepted, .expired, .left, .unknown:
                return nil
            }
        }
        // Sin mis entradas no se sabe si ya estoy (o si me ofrecieron un lugar): no se ofrece anotarse.
        guard !session.isSignedIn || current?.entries != nil, myRegistration == nil, event.rules.registration.open, hasFullPlace,
              event.rules.inAppPaymentBlock(cardAvailable: cardAvailable, now: now()) == nil else { return nil }
        return .canJoin
    }

    /// Mis otras entradas en la lista de este evento (otra función), si hay: «También estás en la lista de la
    /// función del sábado 19 de diciembre, 6:00 p.m.».
    public var otherWaitlistEntries: [String] {
        guard waitlistState != nil, let current = currentEntry else { return [] }
        // Las entradas ya son solo las vigentes (`load()`).
        return (self.current?.entries ?? []).filter { $0.id != current.id }.map { entry in
            Fmt.sentence("También estás en la lista de espera\(sessionName(entry))")
        }
    }

    /// « de la función del sábado 19 de diciembre, 6:00 p.m.», si la entrada es de una función que se conoce.
    private func sessionName(_ entry: WaitlistEntry) -> String {
        guard let id = entry.sessionId, let session = event.sessions.first(where: { $0.id == id }) else { return "" }
        return " de la función del \(Fmt.dayAndTimeInSentence(session.startsAt))"
    }

    /// Cuándo vence el lugar ofrecido: la barra se vuelve a pintar a esa hora (`offerDeadlinePassed()`).
    public var offerDeadline: Date? {
        guard let entry = currentEntry, entry.status == .offered else { return nil }
        return entry.offerExpiresAt
    }

    /// Pasó la hora del lugar ofrecido con la barra a la vista: se dice y se vuelve a cargar (la API ya lo pasó a
    /// la siguiente familia).
    public func offerDeadlinePassed() {
        guard let deadline = offerDeadline, deadline <= now() else { return }
        waitlistNotice = "Venció el lugar que te apartamos. Ya pasó a la siguiente familia de la lista."
        reloads += 1
    }

    /// «Anotarme en la lista de espera». Sin sesión, primero «Entrar».
    public func joinWaitlist() {
        guard waitlistState == .canJoin, let waitlist else { return }
        guard session.isSignedIn else {
            continuation = .waitingForSignIn(next: .joinWaitlist)
            sheet = .signIn
            return
        }
        continuation = nil
        openJoin(waitlist, request: nil)
    }

    /// «Anotarme en la lista de espera» desde el registro, cuando quedan menos lugares que personas: para todo el
    /// grupo, en la función elegida. Como la API: una entrada vigente por familia, evento y función. Se puede
    /// aunque ya tenga registro o esté en la lista de otra función; no si ya estoy en la de esta, o si no se
    /// saben mis entradas.
    public func joinWaitlist(sessionId: String?, partySize: Int) {
        // Sin sesión no se saben mis entradas (`waitlistedSessions` es `nil`).
        guard let waitlist, event.rules.registration.waitlist,
              let waitingIn = waitlistedSessions, !waitingIn.contains(sessionId) else { return }
        continuation = nil
        openJoin(waitlist, request: (sessionId, partySize))
    }

    /// Las funciones (o el evento, `nil`) en cuya lista ya tengo una entrada vigente: el registro no ofrece
    /// anotarse ahí. `nil` si no se saben mis entradas.
    public var waitlistedSessions: Set<String?>? {
        guard let entries = current?.entries else { return nil }
        return Set(entries.map(\.sessionId))
    }

    private func openJoin(_ waitlist: any WaitlistRepository, request: (sessionId: String?, partySize: Int)?) {
        joinModel = WaitlistJoinViewModel(
            event: event,
            repository: waitlist,
            session: session,
            changes: changes,
            now: now(),
            sessionId: request?.sessionId,
            partySize: request?.partySize ?? 1
        ) { [weak self] entry in
            guard let self else { return }
            if let entry, let current = self.current {
                self.loaded = (current.registrations, current.family, (current.entries ?? []) + [entry], current.generation)
            }
            self.sheet = nil
        }
        sheet = .joinWaitlist
    }

    /// El lugar ofrecido, para registrarse con él (`sheet == .acceptOffer`), si todavía se puede aceptar.
    public var offer: WaitlistOffer? {
        guard let entry = currentEntry, entry.offerIsOpen(at: now()) else { return nil }
        return WaitlistOffer(entry)
    }

    /// «Registrarme ahora»: el registro, con los lugares y la función del lugar ofrecido. Si ya venció, lo dice y
    /// vuelve a cargar.
    public func acceptOffer() {
        guard session.isSignedIn else { return }
        guard offer != nil else {
            offerDeadlinePassed()
            return
        }
        continuation = nil
        sheet = .acceptOffer
    }

    /// «Salir de la lista». Si había un lugar ofrecido, se libera para la siguiente familia.
    public func leaveWaitlist() async {
        guard let waitlist, let entry = currentEntry, !isLeavingWaitlist else { return }
        let generation = session.generation
        isLeavingWaitlist = true
        defer { isLeavingWaitlist = false }
        do {
            let left = try await waitlist.leave(entryId: entry.id)
            guard session.generation == generation else { return }
            waitlistNotice = nil
            if let current {
                loaded = (current.registrations, current.family, current.entries?.filter { $0.id != left.id }, current.generation)
            }
            changes.record()
        } catch {
            guard session.generation == generation else { return }
            waitlistNotice = "No pudimos sacarte de la lista. \(AppError(error).message)"
        }
    }

    /// Mi entrada en la lista de este evento: la de un lugar ofrecido antes que la que espera.
    private var currentEntry: WaitlistEntry? {
        let entries = current?.entries ?? []
        return entries.first { $0.status == .offered } ?? entries.first { $0.status == .waiting }
    }

    /// El evento (o alguna de sus funciones próximas) ya no tiene lugar.
    private var hasFullPlace: Bool {
        if let available = event.rules.registration.available, available <= 0 { return true }
        return event.upcomingSessions(now: now()).contains { $0.availability == .full }
    }

    /// «1 lugar», «3 lugares»; apartados: «1 lugar apartado», «3 lugares apartados».
    private static func places(_ count: Int, set: Bool = false) -> String {
        switch (count == 1, set) {
        case (true, false): "1 lugar"
        case (false, false): "\(count) lugares"
        case (true, true): "1 lugar apartado"
        case (false, true): "\(count) lugares apartados"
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
    private var current: (registrations: [MyRegistration], family: [FamilyMember]?, entries: [WaitlistEntry]?, generation: Int)? {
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
        guard case .signedIn(_, let next) = continuation, isAccountReady, sheet == nil, current != nil else { return }
        continuation = nil
        switch next {
        case .register:
            if status == .open {
                sheet = .register
            }
        case .joinWaitlist:
            joinWaitlist()
        case .signIn, .acceptOffer:
            break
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
