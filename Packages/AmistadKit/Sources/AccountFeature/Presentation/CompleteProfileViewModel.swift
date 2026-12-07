import AmistadCore
import Foundation
import Observation

/// «Completar perfil»: después de entrar, si la cuenta todavía no tiene nombre.
///
/// La app lo tiene mientras vive y lo revisa cada vez que cambia la sesión o vuelve al frente. No se puede
/// saltar: mientras falte el nombre la pantalla tapa la app, pero desde ella se puede cerrar sesión.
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

    private var me: Me?
    private let repository: any AccountRepository
    private let session: any AccountSession
    private let now: @Sendable () -> Date

    public init(
        repository: any AccountRepository,
        session: any AccountSession,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.repository = repository
        self.session = session
        self.now = now
    }

    /// La pantalla se muestra: hay sesión y a la cuenta le falta el nombre.
    public var isRequired: Bool {
        session.isSignedIn && (me?.needsProfile ?? false)
    }

    /// El correo con el que entró, para que sepa en qué cuenta está.
    public var email: String? { me?.email }

    public var isSignedIn: Bool { session.isSignedIn }

    /// Lo que la app le dice una vez a la persona: la sesión terminó o la cuenta se borró.
    public var notice: SessionNotice? { session.notice }

    public func dismissNotice() {
        session.dismissNotice()
    }

    /// Revisa si falta el perfil. Si no se pudo saber (sin conexión), no estorba: se vuelve a revisar
    /// la próxima vez.
    public func check() async {
        guard session.isSignedIn else {
            reset()
            return
        }
        guard let loaded = try? await repository.me(), session.isSignedIn else { return }
        let wasRequired = isRequired
        me = loaded
        if loaded.needsProfile, !wasRequired {
            form = ProfileForm(loaded)
            form.name = session.suggestedName ?? ""
            problems = [:]
            errorMessage = nil
        }
    }

    /// «Continuar»: valida y guarda con `updateMe`. La pantalla se cierra sola cuando la cuenta ya tiene nombre.
    public func save() async {
        guard !isSaving else { return }
        problems = form.problems(today: CalendarDay(now()))
        guard problems.isEmpty else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            me = try await repository.updateMe(form.changes(from: me))
        } catch {
            errorMessage = saveFailureMessage(error)
        }
    }

    /// «Cerrar sesión», la única salida sin completar el perfil.
    public func signOut() async {
        await session.signOut()
        reset()
    }

    private func reset() {
        me = nil
        form = ProfileForm()
        problems = [:]
        errorMessage = nil
    }
}
