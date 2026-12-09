import AmistadCore
import Foundation
import Observation

/// Un grupo: de qué se trata, quién lo dirige, cuándo y dónde se reúne, y «Quiero unirme». Sin teléfono ni contacto
/// de quien lo dirige: la API no los da.
///
/// Se pinta de inmediato lo que traía el directorio y se pide el grupo completo (la descripción). Cuenta como
/// cargado solo cuando llegó: si la carga se cancela (otra pestaña) o falla, al volver se pide de nuevo; si falla,
/// se queda lo del directorio con un aviso y «Reintentar».
///
/// Unirse pide cuenta, como registrarse a un evento. Sin sesión, «Quiero unirme» abre «Entrar» (`sheet == .signIn`);
/// si entra, la app avisa cuando la cuenta queda lista (`accountReadinessChanged(_:)`: perfil completo y sin hojas
/// encima) y sigue sola a la confirmación (`sheet == .join`). La marca de «seguir» se suelta si se cierra «Entrar»
/// sin entrar, si la sesión se cierra o cambia antes de quedar lista y si algo falla (el grupo ya no está, o unirse
/// se apagó). Las hojas las presenta la app, que es la que sabe de «Entrar» y de «Completar perfil».
@MainActor
@Observable
public final class GroupDetailViewModel {
    /// La hoja que pide abrir.
    public enum Sheet: String, Identifiable, Sendable {
        case signIn
        /// La confirmación: la hoja de `joinModel`.
        case join

        public var id: String { rawValue }
    }

    public private(set) var state: ViewState<GroupDetail>
    /// No se pudo traer el grupo completo y solo se ve lo del directorio: se explica y se ofrece reintentar.
    public private(set) var detailError: AppError?

    /// La hoja abierta; la app la presenta y la vuelve `nil` al cerrarse.
    public var sheet: Sheet? {
        didSet {
            if sheet != .join {
                joinModel = nil
            }
            guard sheet == nil, continuation == .waitingForSignIn else { return }
            // Se cerró «Entrar»: sigue cuando la cuenta quede lista con la sesión de ahora (ya, si la app avisó antes
            // de cerrarse la hoja). Si no entró, entrar después (por otro lado) es otra sesión, y ya no se sigue.
            continuation = .signInClosed(generation: session.generation)
            continueIfReady()
        }
    }

    /// La confirmación, mientras está abierta.
    public private(set) var joinModel: GroupJoinViewModel?

    private let id: GroupSummary.ID
    private let repository: any GroupsRepository
    private let profiles: any JoinProfileRepository
    private let session: any SessionStatus
    private let isEnabled: @MainActor () -> Bool
    private var loaded = false
    private var isLoading = false
    /// «Quiero unirme» sin sesión: lo que falta para seguir solo a la confirmación.
    private var continuation: Continuation?
    /// La app dijo que la cuenta está lista (sesión, perfil completo, sin hojas encima).
    private var isAccountReady = false
    /// La sesión con que se mandó la solicitud: mientras sea la de ahora, se ve «Solicitud enviada».
    private var requestedWith: Int?
    /// Al mandar, la API dijo que el grupo ya no está.
    private var goneWhenJoining = false

    private enum Continuation: Equatable {
        /// Tocó «Quiero unirme» sin sesión y «Entrar» sigue abierta.
        case waitingForSignIn
        /// Se cerró «Entrar» con esta sesión; falta que la cuenta quede lista con ella.
        case signInClosed(generation: Int)
    }

    /// - Parameters:
    ///   - group: el grupo como venía en el directorio, para pintar algo mientras llega el completo.
    ///   - profiles: mi perfil, para la confirmación.
    ///   - isEnabled: si los grupos están encendidos en la configuración remota (`features.groups`); apagados, no
    ///     se ofrece unirse.
    public init(
        group: GroupSummary,
        repository: any GroupsRepository,
        profiles: any JoinProfileRepository,
        session: any SessionStatus,
        isEnabled: @escaping @MainActor () -> Bool = { true }
    ) {
        id = group.id
        self.repository = repository
        self.profiles = profiles
        self.session = session
        self.isEnabled = isEnabled
        state = .loaded(GroupDetail(group: group, description: nil))
    }

    // MARK: - Lo que se muestra

    public var title: String { state.value?.group.name ?? "" }

    /// «Grupos pequeños · Norte».
    public var overline: String? {
        guard let group = state.value?.group else { return nil }
        return [group.type.title, group.zone.flatMap { $0.isEmpty ? nil : $0 }].compactMap { $0 }.joined(separator: " · ")
    }

    /// «Miércoles · 8:00 p.m.».
    public var schedule: String? { state.value.flatMap { GroupText.schedule($0.group) } }

    /// Quién lo dirige: su nombre, sin contacto.
    public var leader: String? { state.value?.group.leaderName.flatMap { $0.isEmpty ? nil : $0 } }

    /// Dónde se reúne, como lo escribió el panel (texto libre: no se ofrece mapa).
    public var place: String? { state.value?.group.place.flatMap { $0.isEmpty ? nil : $0 } }

    /// «Zona Norte».
    public var zone: String? { state.value?.group.zone.flatMap { $0.isEmpty ? nil : "Zona \($0)" } }

    public var description: String? { state.value?.description.map(\.localized).flatMap { $0.isEmpty ? nil : $0 } }

    /// El grupo ya no está en el directorio (se borró o se desactivó; lo dijo su carga o la API al mandar): no se
    /// ofrece unirse.
    public var isGone: Bool { detailError?.code == "not_found" || goneWhenJoining }

    /// Se ofrece «Quiero unirme».
    public var canJoin: Bool { isEnabled() && !isGone && !isRequested }

    /// Ya se mandó la solicitud con la sesión de ahora: «Solicitud enviada».
    public var isRequested: Bool { session.isSignedIn && requestedWith == session.generation }

    // MARK: - Cargar

    /// Al aparecer: si el grupo completo ya llegó, no se pide de nuevo; si no llegó (se canceló o falló), sí.
    public func loadIfNeeded() async {
        guard !loaded, !isLoading else { return }
        await load()
    }

    /// Pide el grupo completo. Lo que ya se ve se queda si falla.
    public func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let detail = try await repository.group(id: id)
            state = .loaded(detail)
            detailError = nil
            loaded = true
        } catch {
            // Cancelada (otra pestaña): no es un error; al volver se pide de nuevo.
            guard !isCancellation(error) else { return }
            detailError = AppError(error)
        }
    }

    // MARK: - Unirse

    /// «Quiero unirme». Sin sesión, primero «Entrar».
    public func join() {
        guard canJoin else { return }
        if session.isSignedIn {
            // Lo pidió ella misma: ya no hay nada que seguir después.
            continuation = nil
            openJoin()
        } else {
            continuation = .waitingForSignIn
            sheet = .signIn
        }
    }

    /// La app avisa si la cuenta está lista: con sesión, el perfil completo y ninguna hoja encima. Si «Quiero
    /// unirme» esperaba a que entrara con esta sesión, sigue a la confirmación.
    public func accountReadinessChanged(_ isReady: Bool) {
        isAccountReady = isReady
        continueIfReady()
    }

    /// Sigue a la confirmación si todo está listo: se cerró «Entrar» y la cuenta está lista con la sesión de
    /// entonces, sin importar en qué orden avisó la app. Si la sesión cambió (salió, entró otra cuenta, o no había
    /// entrado) o ya no se puede unirse (el grupo ya no está, los grupos se apagaron), suelta la marca sin abrir nada.
    private func continueIfReady() {
        guard case .signInClosed(let generation) = continuation, isAccountReady else { return }
        continuation = nil
        guard session.generation == generation, canJoin else { return }
        openJoin()
    }

    private func openJoin() {
        guard let group = state.value?.group else { return }
        let generation = session.generation
        joinModel = GroupJoinViewModel(
            group: group,
            repository: repository,
            profiles: profiles,
            session: session,
            sent: { [weak self] in self?.requestedWith = generation },
            gone: { [weak self] in self?.goneWhenJoining = true },
            // La sesión terminó con la hoja abierta (la API contestó `unauthenticated`): «Entrar» y, con la cuenta
            // lista, la confirmación otra vez, como al tocar «Quiero unirme» sin sesión.
            signIn: { [weak self] in self?.join() }
        )
        sheet = .join
    }
}
