import AmistadCore
import Foundation
import Observation

/// «Mi cuenta»: ver y editar mis datos, cerrar sesión y borrar la cuenta.
///
/// **Borrar con Apple.** La App Store pide revocar el token de «Iniciar sesión con Apple» al borrar la cuenta; la API lo
/// hace con el código de una confirmación con Apple pedida justo antes (`deleteMe(appleAuthorizationCode:)`). Si la
/// cuenta tiene Apple entre sus identidades (`AccountSession.linkedProviders`, no solo con la que entró esta vez):
/// 1. Primero se sabe si se puede borrar (`deletionCheck()`, lo que la app alcanza a ver de la regla de la API): con
///    lugares en eventos que no han terminado, se explica como `HasActiveRegistrations` y no se le pide nada a Apple.
/// 2. Se le pide a la persona confirmar con Apple. El código va en una sola llamada a `deleteMe` y no se guarda: ni en
///    una propiedad, ni en el teléfono, ni en bitácoras; otro intento pide otra confirmación.
/// 3. Si cierra la hoja de Apple, no se borra nada. Si Apple falla o no está, se dice (`appleProblem`) y puede
///    «Borrar de todos modos» (`deleteWithoutApple()`): la cuenta se borra y el aviso explica cómo quitar el acceso en
///    Ajustes.
///
/// Una cuenta solo de Google borra como siempre, sin pedir nada a Apple.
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
    /// Confirmar con Apple falló o no está disponible: se dice, con «Borrar de todos modos».
    public var appleProblem: AppleConfirmationProblem?
    /// La cuenta se borró: la pantalla se cierra y la app avisa.
    public private(set) var isDeleted = false
    /// La confirmación con Apple falló con esta sesión: «Borrar de todos modos» se permite una vez.
    private var mayDeleteWithoutApple: Int?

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

    /// Con Apple entre las identidades de mi cuenta, borrarla pide confirmar con Apple.
    public var deletionAsksApple: Bool { session.linkedProviders.contains(.apple) }

    /// Lo que dice «¿Borrar tu cuenta?».
    public var deletionMessage: String {
        let base = "Se borran tu perfil y tus datos de contacto, y sales de tu familia. Tus registros pasados se quedan, sin tu nombre. No se puede deshacer."
        return deletionAsksApple ? "\(base) Te pediremos confirmar con Apple." : base
    }

    /// Borra la cuenta, ya confirmado en el diálogo. Si la API no deja, explica por qué en `deletionBlocked`. Con Apple,
    /// primero revisa que se pueda y luego le pide a la persona confirmar con Apple (`apple`).
    public func deleteAccount(confirmingWith apple: any AppleReauthorizing) async {
        guard !isDeleting, state.value != nil else { return }
        let generation = session.generation
        mayDeleteWithoutApple = nil
        appleProblem = nil
        isDeleting = true
        defer { isDeleting = false }
        guard deletionAsksApple else {
            await delete(appleAuthorizationCode: nil, appleAccessRemains: false, generation: generation)
            return
        }
        // 1. Si se sabe que no se puede, no se le pide a Apple: el código no serviría para nada.
        do {
            let blocking = try await repository.deletionCheck().blockingRegistrations
            guard session.generation == generation else { return }
            if blocking > 0 {
                deletionBlocked = DeletionBlocked(registrations: blocking, waitlistEntries: 0)
                return
            }
        } catch {
            guard session.generation == generation else { return }
            errorMessage = Self.deletionFailure(error)
            return
        }
        // 2. Apple.
        let confirmation = await apple.confirm()
        guard session.generation == generation else { return }
        switch confirmation {
        case .authorized(let code):
            await delete(appleAuthorizationCode: code, appleAccessRemains: false, generation: generation)
        case .cancelled:
            // Cerró la hoja: no se borra nada. Puede volver a intentarlo.
            break
        case .failed:
            mayDeleteWithoutApple = generation
            appleProblem = AppleConfirmationProblem()
        }
    }

    /// «Borrar de todos modos», después de que confirmar con Apple falló: se borra sin revocar el token, y el aviso dice
    /// cómo quitar el acceso en Ajustes.
    public func deleteWithoutApple() async {
        let generation = session.generation
        guard !isDeleting, state.value != nil, mayDeleteWithoutApple == generation else { return }
        mayDeleteWithoutApple = nil
        appleProblem = nil
        isDeleting = true
        defer { isDeleting = false }
        await delete(appleAuthorizationCode: nil, appleAccessRemains: true, generation: generation)
    }

    /// `deleteMe`, con el código de Apple si lo hay. El código solo vive en esta llamada.
    private func delete(appleAuthorizationCode: AppleAuthorizationCode?, appleAccessRemains: Bool, generation: Int) async {
        do {
            let result = try await repository.deleteMe(appleAuthorizationCode: appleAuthorizationCode)
            guard session.generation == generation else { return }
            switch result {
            case .deleted:
                isDeleted = true
                await session.endAfterDeletion(appleAccessRemains: appleAccessRemains)
            case .blocked(let registrations, let waitlistEntries):
                deletionBlocked = DeletionBlocked(registrations: registrations, waitlistEntries: waitlistEntries)
            }
        } catch {
            guard session.generation == generation else { return }
            errorMessage = Self.deletionFailure(error)
        }
    }

    static func deletionFailure(_ error: any Error) -> String {
        let error = AppError(error)
        return error.codeMessage ?? (error.reason == .failed ? "No pudimos borrar tu cuenta. Inténtalo de nuevo." : error.message)
    }
}

/// Confirmar con Apple falló o no está disponible, como se le explica a la persona.
public struct AppleConfirmationProblem: Hashable, Sendable, Identifiable {
    public init() {}

    public var id: String { "apple" }
    public let title = "No pudimos confirmar con Apple"
    public let message = "Puedes intentarlo de nuevo más tarde, o borrar tu cuenta de todos modos. Si la borras así, quita después el acceso en Ajustes → Apple ID → Iniciar sesión con Apple."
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
