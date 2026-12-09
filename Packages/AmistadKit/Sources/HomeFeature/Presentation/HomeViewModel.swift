import AmistadCore
import Foundation
import Observation

/// Inicio. Se arma con dos llamadas a la vez: lo público y, con sesión, lo mío.
@MainActor
@Observable
public final class HomeViewModel {
    /// Lo público de Inicio.
    public private(set) var state: ViewState<HomeFeed> = .loading
    /// Lo mío: el saludo y mis registros. `nil` sin sesión, si no se pudo cargar o si es de otra sesión.
    public var mine: HomeMine? {
        guard session.isSignedIn, let loadedMine, loadedMine.generation == session.generation else { return nil }
        return loadedMine.mine
    }

    /// Lo mío, y de qué sesión es.
    private var loadedMine: (mine: HomeMine, generation: Int)?
    private let repository: any HomeRepository
    private let session: any SessionStatus
    private let registrationChanges: any RegistrationChanges
    private let onConfig: @MainActor (RemoteConfig) -> Void
    private let hasSavedTickets: @MainActor () async -> Bool
    private let now: @Sendable () -> Date

    /// Inicio no cargó y hay boletos guardados en el teléfono: el error ofrece «Mis boletos» (sin señal en la puerta,
    /// el QR guardado sigue a un toque).
    public private(set) var offersSavedTickets = false

    /// - Parameters:
    ///   - registrationChanges: avisa cuando me registro a un evento o cancelo un registro: «Tu próximo
    ///     evento» vuelve a cargar sin esperar a que cambie la sesión.
    ///   - inviteURL: lo que se comparte desde «Invita a alguien».
    ///   - onConfig: recibe la configuración remota cada vez que llega; la app la guarda.
    ///   - hasSavedTickets: si hay boletos de mi cuenta guardados en el teléfono (para ofrecerlos si Inicio no carga).
    ///   - now: la hora de ahora; las pruebas la fijan.
    public init(
        repository: any HomeRepository,
        session: any SessionStatus,
        registrationChanges: any RegistrationChanges,
        inviteURL: URL,
        onConfig: @escaping @MainActor (RemoteConfig) -> Void = { _ in },
        hasSavedTickets: @escaping @MainActor () async -> Bool = { false },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.session = session
        self.registrationChanges = registrationChanges
        self.inviteURL = inviteURL
        self.onConfig = onConfig
        self.hasSavedTickets = hasSavedTickets
        self.now = now
    }

    /// El sitio de la iglesia, para invitar a alguien.
    public let inviteURL: URL

    /// Si la persona tiene sesión.
    public var isSignedIn: Bool { session.isSignedIn }

    /// Cambia con cada entrada y cada salida, y cada vez que me registro o cancelo: Inicio vuelve a cargar.
    public var reloadKey: [Int] { [session.generation, registrationChanges.version] }

    /// «Sábado 12 de diciembre».
    public var today: String { Fmt.longDay(now()) }

    /// «Hola» o «Hola, Ana».
    public var greeting: String {
        let name = mine?.me.firstName ?? ""
        return name.isEmpty ? "Hola" : "Hola, \(name)"
    }

    /// El nombre para el avatar de «Mi cuenta»; `nil` muestra el ícono genérico.
    public var accountName: String? {
        guard let name = mine?.me.name, !name.isEmpty else { return nil }
        return name
    }

    /// Las secciones de Inicio, ya decididas. `nil` mientras no ha llegado lo público.
    public var content: HomeContent? {
        state.value.map { HomeContent(feed: $0, mine: mine, now: now(), site: inviteURL, isSignedIn: session.isSignedIn) }
    }

    /// Terminó el mantenimiento o se aceptó la versión (la compuerta se destapó): Inicio vuelve a cargar, para que no
    /// se quede el error ni lo de antes del bloqueo.
    public func serviceReopened() async {
        await load()
    }

    public func load() async {
        let signedIn = session.isSignedIn
        let generation = session.generation
        let version = registrationChanges.version
        async let personal = loadMine(signedIn: signedIn)
        do {
            let feed = try await repository.feed(from: CalendarDay(now()))
            state = .loaded(feed)
            offersSavedTickets = false
            onConfig(feed.config)
        } catch {
            // Cancelada (la pantalla dejó de verse): no es un error ni cuenta como hecha; al volver se pide de nuevo.
            if !isCancellation(error) {
                state.fail(with: error)
                let saved = signedIn ? await hasSavedTickets() : false
                offersSavedTickets = saved && session.isSignedIn && session.generation == generation
            }
        }
        let result = await personal
        // Lo mío pedido con otra sesión (otra cuenta, o ninguna) se descarta. También si mientras llegaba me
        // registré o cancelé: ya viene lo nuevo y esto no debe pisarlo.
        guard session.generation == generation, registrationChanges.version == version else { return }
        switch result {
        case .signedOut:
            loadedMine = nil
        case .loaded(let loaded):
            loadedMine = (loaded, generation)
        case .failed:
            // Un refresco que falla no borra el saludo ni «Tu próximo evento»: se quedan los de antes.
            break
        }
    }

    private enum Personal {
        case signedOut
        case loaded(HomeMine)
        case failed
    }

    private func loadMine(signedIn: Bool) async -> Personal {
        guard signedIn else { return .signedOut }
        do {
            return .loaded(try await repository.mine())
        } catch {
            return .failed
        }
    }
}
