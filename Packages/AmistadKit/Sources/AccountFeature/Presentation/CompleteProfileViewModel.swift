import AmistadCore
import Foundation
import Observation

/// «Completar perfil»: después de entrar, si la cuenta todavía no tiene nombre.
///
/// La app lo tiene mientras vive y lo revisa cada vez que cambia la sesión o vuelve al frente. No se puede
/// saltar: mientras falte el nombre la pantalla tapa la app, pero desde ella se puede cerrar sesión. Si al
/// entrar no se pudo saber (sin conexión), lo vuelve a intentar unas veces, cada vez con más espera.
///
/// Nunca se pide encima de otra hoja: las hojas de la raíz avisan al abrirse y al terminar de cerrarse
/// (`holdPresentation` y `releasePresentation`) y la pantalla espera a que no quede ninguna. Al revés,
/// mientras la pantalla tapa la app (`isCovering`), la raíz no abre hojas: lo que llega por una notificación
/// espera a que el perfil quede completo y la pantalla termine de cerrarse.
///
/// También le pasa a la raíz de la app el aviso de la sesión (`notice`), que se muestra una vez.
@MainActor
@Observable
public final class CompleteProfileViewModel {
    public var form = ProfileForm()
    /// Lo que está mal, por dato. Se llena al tocar «Continuar».
    public private(set) var problems: [ProfileField: String] = [:]
    public private(set) var isSaving = false
    public var errorMessage: String?

    /// La cuenta, y de qué sesión es.
    private var loaded: (me: Me, generation: Int)?
    /// Las hojas de la raíz abiertas (o cerrándose).
    private var holds: Set<UUID> = []
    /// La pantalla se presentó y todavía no termina de cerrarse.
    private var coverShown = false
    private let repository: any AccountRepository
    private let session: any AccountSession
    private let now: @Sendable () -> Date
    private let retryDelays: [Duration]
    private let sleep: @Sendable (Duration) async throws -> Void

    /// - Parameters:
    ///   - retryDelays: cuánto esperar antes de cada reintento si no se pudo saber si falta el perfil.
    ///   - sleep: cómo se espera; las pruebas no esperan.
    public init(
        repository: any AccountRepository,
        session: any AccountSession,
        now: @escaping @Sendable () -> Date = { Date() },
        retryDelays: [Duration] = [.seconds(2), .seconds(5), .seconds(15), .seconds(30)],
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.repository = repository
        self.session = session
        self.now = now
        self.retryDelays = retryDelays
        self.sleep = sleep
    }

    /// La pantalla se muestra: hay sesión, a esta cuenta le falta el nombre y no hay otra hoja en la raíz.
    public var isRequired: Bool {
        needsProfile && holds.isEmpty
    }

    /// La pantalla tapa la app: se pide, o todavía se está cerrando. Mientras, la raíz no abre hojas.
    public var isCovering: Bool {
        isRequired || coverShown
    }

    /// Lo que esperaba a que la persona entrara (registrarse a un evento) ya puede seguir: hay sesión, ya se
    /// sabe que la cuenta de esta sesión tiene su perfil completo, la pantalla no tapa la app y no queda
    /// ninguna hoja abierta o cerrándose en la raíz. Mientras no se sepa (la revisión no ha contestado), no.
    public var isAccountReady: Bool {
        guard let current else { return false }
        return !current.needsProfile && !coverShown && holds.isEmpty
    }

    /// Hay una hoja abierta (o cerrándose) en la raíz: lo que abre una notificación o un enlace espera a que se
    /// cierre, para no empujarse debajo ni cerrar la hoja de nadie.
    public var hasOpenSheet: Bool {
        !holds.isEmpty
    }

    /// El aviso se muestra cuando no tapa nada ni lo tapa nada (tampoco la pantalla mientras se cierra).
    public var showsNotice: Bool {
        session.notice != nil && !needsProfile && !coverShown && holds.isEmpty
    }

    /// El correo con el que entró, para que sepa en qué cuenta está.
    public var email: String? { current?.email }

    public var isSignedIn: Bool { session.isSignedIn }

    /// Se está cerrando la sesión: «Cerrar sesión» muestra que trabaja y no se puede tocar otra vez.
    public var isSigningOut: Bool { session.isSigningOut }

    /// Cambia con cada entrada y cada salida: la raíz vuelve a revisar el perfil.
    public var sessionGeneration: Int { session.generation }

    /// Lo que la app le dice una vez a la persona: la sesión terminó o la cuenta se borró.
    public var notice: SessionNotice? { session.notice }

    public func dismissNotice() {
        session.dismissNotice()
    }

    /// Se abrió una hoja en la raíz: «Completar perfil» espera.
    public func holdPresentation(_ id: UUID) {
        holds.insert(id)
    }

    /// La hoja terminó de cerrarse (o su vista ya no está).
    public func releasePresentation(_ id: UUID) {
        holds.remove(id)
    }

    /// La pantalla se presentó.
    public func coverPresented() {
        coverShown = true
    }

    /// La pantalla terminó de cerrarse.
    public func coverDismissed() {
        coverShown = false
    }

    /// Revisa si falta el perfil. Si no se pudo saber (sin conexión), no estorba: reintenta unas veces con
    /// más espera cada vez, y se vuelve a revisar al volver al frente.
    public func check() async {
        guard session.isSignedIn else {
            reset()
            return
        }
        let generation = session.generation
        var delays = retryDelays[...]
        while true {
            if let me = try? await repository.me() {
                apply(me, generation: generation)
                return
            }
            // Ya es otra sesión, o ya se sabe de esta (de antes): no hace falta insistir.
            guard session.isSignedIn, session.generation == generation, loaded?.generation != generation,
                  let delay = delays.popFirst() else { return }
            do {
                try await sleep(delay)
            } catch {
                return
            }
            guard session.isSignedIn, session.generation == generation else { return }
        }
    }

    /// La app volvió al frente: abre una sesión guardada que no se pudo leer al arrancar y vuelve a revisar.
    public func becameActive() async {
        session.restoreIfNeeded()
        await check()
    }

    /// «Continuar»: valida y guarda con `updateMe`. La pantalla se cierra sola cuando la cuenta ya tiene nombre.
    public func save() async {
        guard !isSaving, !session.isSigningOut, let current else { return }
        problems = form.problems(today: CalendarDay(now()))
        guard problems.isEmpty else { return }
        let generation = session.generation
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let saved = try await repository.updateMe(form.changes(from: current))
            guard session.generation == generation else { return }
            loaded = (saved, generation)
        } catch {
            guard session.generation == generation else { return }
            if let fields = rejectedFields(error) {
                // Lo que la API no aceptó va junto a su campo.
                problems = fields
            } else {
                errorMessage = saveFailureMessage(error)
            }
        }
    }

    /// «Cerrar sesión», la única salida sin completar el perfil.
    public func signOut() async {
        await session.signOut()
        reset()
    }

    // MARK: - Privado

    /// La cuenta de la sesión de ahora; la de otra sesión no cuenta.
    private var current: Me? {
        guard session.isSignedIn, let loaded, loaded.generation == session.generation else { return nil }
        return loaded.me
    }

    private var needsProfile: Bool {
        current?.needsProfile ?? false
    }

    /// Una respuesta de `me`: si es de otra sesión, se descarta.
    private func apply(_ me: Me, generation: Int) {
        guard session.isSignedIn, session.generation == generation else { return }
        let wasRequired = needsProfile
        loaded = (me, generation)
        if me.needsProfile, !wasRequired {
            form = ProfileForm(me)
            form.name = session.suggestedName ?? ""
            problems = [:]
            errorMessage = nil
        }
    }

    private func reset() {
        loaded = nil
        form = ProfileForm()
        problems = [:]
        errorMessage = nil
    }
}
