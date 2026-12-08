import AmistadCore
import Foundation
import Observation

/// «Mi cuenta»: ver y editar mis datos, cerrar sesión y borrar la cuenta.
@MainActor
@Observable
public final class AccountViewModel {
    /// Mis datos como están guardados. Si son de otra sesión, cuenta como cargando.
    public var state: ViewState<Me> {
        guard session.isSignedIn, loadedGeneration == session.generation else { return .loading }
        return loadedState
    }
    /// Lo que se escribe en pantalla.
    public var form = ProfileForm()
    /// Lo que está mal, por dato. Se llena al tocar «Guardar».
    public private(set) var problems: [ProfileField: String] = [:]
    public private(set) var isSaving = false
    public private(set) var isDeleting = false
    /// Se guardó: la pantalla lo confirma un momento.
    public private(set) var didSave = false
    /// Un error al guardar o al borrar, para mostrar en alerta.
    public var errorMessage: String?
    /// La API no dejó borrar la cuenta: por qué y qué hacer.
    public var deletionBlocked: DeletionBlocked?
    /// La cuenta se borró: la pantalla se cierra y la app avisa.
    public private(set) var isDeleted = false

    private var loadedState: ViewState<Me> = .loading
    /// De qué sesión es `loadedState`.
    private var loadedGeneration: Int?
    private let repository: any AccountRepository
    private let session: any AccountSession
    private let now: @Sendable () -> Date
    private let signOutWarning: @MainActor () -> String?
    private let reviews: @MainActor () -> [PendingReview]
    private let legalLinks: @MainActor () -> LegalLinks

    /// - Parameters:
    ///   - signOutWarning: lo que hay que saber antes de salir, si algo (p. ej. en Servidores, entradas marcadas sin
    ///     subir). La app lo da; Cuenta no sabe de qué se trata.
    ///   - pendingReviews: lo pendiente que se revisa en otra pantalla (en Servidores, un cobro sin confirmar en un
    ///     evento): «Mi cuenta» lleva a cada uno.
    ///   - legal: el aviso de privacidad y los términos, si «Mi cuenta» los muestra (Servidores, que no tiene «Más»).
    public init(
        repository: any AccountRepository,
        session: any AccountSession,
        now: @escaping @Sendable () -> Date = { Date() },
        signOutWarning: @escaping @MainActor () -> String? = { nil },
        pendingReviews: @escaping @MainActor () -> [PendingReview] = { [] },
        legal: @escaping @MainActor () -> LegalLinks = { .none }
    ) {
        self.reviews = pendingReviews
        legalLinks = legal
        self.repository = repository
        self.session = session
        self.now = now
        self.signOutWarning = signOutWarning
    }

    /// Lo que dice «¿Cerrar sesión?» antes de salir.
    public var signOutMessage: String {
        let base = "Este teléfono deja de recibir tus avisos hasta que vuelvas a entrar."
        guard let warning = signOutWarning() else { return base }
        return "\(warning) \(base)"
    }

    public var isSignedIn: Bool { session.isSignedIn }

    /// El aviso de privacidad y los términos, si «Mi cuenta» los muestra.
    public var legal: LegalLinks { legalLinks() }

    /// Lo pendiente a lo que «Mi cuenta» lleva, con sesión.
    public var pendingReviews: [PendingReview] {
        session.isSignedIn ? reviews() : []
    }

    /// Cambia con cada entrada y cada salida: la pantalla vuelve a cargar.
    public var sessionGeneration: Int { session.generation }

    /// Se está cerrando la sesión: «Cerrar sesión» muestra que trabaja.
    public var isSigningOut: Bool { session.isSigningOut }

    /// El correo de inicio de sesión: se muestra, no se edita.
    public var email: String? { state.value?.email }

    /// Hay algo distinto de lo guardado.
    public var hasChanges: Bool {
        guard let me = state.value else { return false }
        return !form.changes(from: me).isEmpty
    }

    public var canSave: Bool { hasChanges && !isSaving }

    /// Se llama al abrir la pantalla y al jalar para refrescar. Lo que se estaba escribiendo se queda.
    public func load() async {
        guard session.isSignedIn else { return }
        let generation = session.generation
        if loadedGeneration != generation {
            loadedState = .loading
            loadedGeneration = generation
            form = ProfileForm()
        }
        loadedState.startLoading()
        do {
            let me = try await repository.me()
            // Una respuesta pedida con otra sesión se descarta.
            guard session.isSignedIn, session.generation == generation else { return }
            let editing = hasChanges
            loadedState = .loaded(me)
            if !editing {
                form = ProfileForm(me)
            }
        } catch {
            // De otra sesión, o cancelada (no es un error ni cuenta como hecha).
            guard session.isSignedIn, session.generation == generation, !isCancellation(error) else { return }
            loadedState.fail(with: error)
        }
    }

    /// «Guardar»: valida y manda solo lo que cambió.
    public func save() async {
        guard let me = state.value, !isSaving else { return }
        didSave = false
        problems = form.problems(today: CalendarDay(now()))
        guard problems.isEmpty else { return }
        let changes = form.changes(from: me)
        guard !changes.isEmpty else { return }
        let generation = session.generation
        isSaving = true
        defer { isSaving = false }
        do {
            let saved = try await repository.updateMe(changes)
            guard session.generation == generation else { return }
            loadedState = .loaded(saved)
            form = ProfileForm(saved)
            didSave = true
        } catch {
            guard session.generation == generation else { return }
            errorMessage = saveFailureMessage(error)
        }
    }

    /// Deja el formulario como está guardado.
    public func discardChanges() {
        guard let me = state.value else { return }
        form = ProfileForm(me)
        problems = [:]
    }

    public func signOut() async {
        await session.signOut()
    }

    /// Borra la cuenta, ya confirmado. Si la API no deja, explica por qué en `deletionBlocked`.
    public func deleteAccount() async {
        guard !isDeleting, state.value != nil else { return }
        let generation = session.generation
        isDeleting = true
        defer { isDeleting = false }
        do {
            let result = try await repository.deleteMe()
            guard session.generation == generation else { return }
            switch result {
            case .deleted:
                isDeleted = true
                await session.endAfterDeletion()
            case .blocked(let registrations, let waitlistEntries):
                deletionBlocked = DeletionBlocked(registrations: registrations, waitlistEntries: waitlistEntries)
            }
        } catch {
            guard session.generation == generation else { return }
            let error = AppError(error)
            errorMessage = error.codeMessage ?? (error.reason == .failed
                ? "No pudimos borrar tu cuenta. Inténtalo de nuevo."
                : error.message)
        }
    }
}

/// Por qué no se pudo borrar la cuenta, como se le explica a la persona.
public struct DeletionBlocked: Hashable, Sendable, Identifiable {
    public let registrations: Int
    public let waitlistEntries: Int

    public init(registrations: Int, waitlistEntries: Int) {
        self.registrations = registrations
        self.waitlistEntries = waitlistEntries
    }

    public var id: String { "\(registrations)-\(waitlistEntries)" }

    public static let title = "Todavía no puedes borrar tu cuenta"

    public var title: String { Self.title }

    /// «Tienes 2 registros y 1 lugar en lista de espera en eventos que no han terminado…». Si soy el último
    /// adulto con cuenta de mi familia, cuentan también los de mi familia.
    public var message: String {
        var places: [String] = []
        if registrations > 0 {
            places.append(registrations == 1 ? "1 registro" : "\(registrations) registros")
        }
        if waitlistEntries > 0 {
            places.append(waitlistEntries == 1 ? "1 lugar en lista de espera" : "\(waitlistEntries) lugares en lista de espera")
        }
        let what = places.isEmpty ? "lugares" : places.joined(separator: " y ")
        return "Tienes \(what) en eventos que no han terminado, tuyos o de tu familia. "
            + "Cancela esos lugares, o espera a que pasen los eventos, y vuelve a intentarlo."
    }
}

/// Algo pendiente que se revisa en otra pantalla de la app: a dónde lleva (`id`, lo entiende la app) y qué dice el botón.
public struct PendingReview: Hashable, Identifiable, Sendable {
    public let id: String
    public let label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}
