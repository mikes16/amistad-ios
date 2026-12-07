import AmistadCore
import Foundation
import Observation

/// Mi cuenta sin red, para vistas previas y pruebas. Guarda en memoria lo que se cambia.
public actor FakeAccountRepository: AccountRepository {
    private var account: Me
    private var error: AppError?
    private let deletion: AccountDeletion

    /// Cuántas veces se pidió `me`.
    public private(set) var requests = 0
    /// Los cambios que se guardaron, en orden.
    public private(set) var savedChanges: [ProfileChanges] = []
    public private(set) var deleteRequests = 0

    /// - Parameters:
    ///   - failing: si es `true`, todo falla sin conexión.
    ///   - deletion: lo que contesta `deleteMe`.
    public init(me: Me = .sample, failing: Bool = false, deletion: AccountDeletion = .deleted) {
        account = me
        error = failing ? AppError(.offline) : nil
        self.deletion = deletion
    }

    /// Desde ahora falla (`nil`: ya no falla).
    public func setFailure(_ error: AppError?) {
        self.error = error
    }

    public func me() async throws -> Me {
        requests += 1
        if let error { throw error }
        return account
    }

    public func updateMe(_ changes: ProfileChanges) async throws -> Me {
        if let error { throw error }
        savedChanges.append(changes)
        account = account.applying(changes)
        return account
    }

    public func deleteMe() async throws -> AccountDeletion {
        deleteRequests += 1
        if let error { throw error }
        return deletion
    }
}

extension Me {
    /// Como queda después de guardar estos cambios, igual que en la API.
    func applying(_ changes: ProfileChanges) -> Me {
        Me(
            personId: personId,
            name: changes.name ?? name,
            email: email,
            phone: changes.phone.applied(to: phone),
            birthDate: changes.birthDate.applied(to: birthDate),
            language: changes.language ?? language,
            hasStaffAccess: hasStaffAccess,
            hasPanelAccess: hasPanelAccess
        )
    }
}

extension FieldChange {
    func applied(to value: Value?) -> Value? {
        switch self {
        case .keep: return value
        case .set(let newValue): return newValue
        case .clear: return nil
        }
    }
}

/// Una sesión en memoria: entra y sale sin guardar nada. Es `@Observable`, como la de la app, para que
/// las vistas previas cambien al entrar o salir. Cada entrada y cada salida cambian `generation`.
@MainActor
@Observable
public final class FakeAccountSession: AccountSession {
    /// Lo que hizo, en orden.
    public enum Call: Equatable, Sendable {
        case apple(identityToken: String, nonce: String, fullName: String?)
        case google
        case devToken(String)
        case signOut
        case endAfterDeletion
    }

    public private(set) var isSignedIn: Bool
    public private(set) var generation = 0
    public private(set) var isSigningOut = false
    /// Siempre la misma cuenta.
    public var accountKey: String? { isSignedIn ? "cuenta-de-ejemplo" : nil }
    public private(set) var notice: SessionNotice?
    public private(set) var suggestedName: String?
    public var providers: [SignInProvider]
    public private(set) var calls: [Call] = []
    /// Si no es `nil`, entrar con Apple o Google falla con esto.
    public var signInError: SignInError?
    /// Si entrar con un token de desarrollo se permite.
    public var allowsDevToken = true
    /// Una sesión guardada que `restoreIfNeeded()` abre.
    public var savedSession = false
    /// Si no es `nil`, entrar con Google espera esto antes de terminar: las pruebas ven la pantalla trabajando.
    public var pendingSignIn: (@MainActor () async -> Void)?

    public init(isSignedIn: Bool = true, providers: [SignInProvider] = [.apple, .google], suggestedName: String? = nil) {
        self.isSignedIn = isSignedIn
        self.providers = providers
        self.suggestedName = suggestedName
    }

    public var signOutCount: Int { calls.filter { $0 == .signOut }.count }

    public func dismissNotice() {
        notice = nil
    }

    public func signInWithApple(identityToken: String, nonce: String, fullName: String?) async throws {
        calls.append(.apple(identityToken: identityToken, nonce: nonce, fullName: fullName))
        if let signInError { throw signInError }
        suggestedName = fullName
        setSignedIn(true)
    }

    public func signInWithGoogle() async throws {
        calls.append(.google)
        await pendingSignIn?()
        if let signInError { throw signInError }
        setSignedIn(true)
    }

    public func signIn(devToken: String) async throws {
        calls.append(.devToken(devToken))
        guard allowsDevToken else { throw SignInError.notConfigured }
        setSignedIn(true)
    }

    public func signOut() async {
        guard isSignedIn else { return }
        calls.append(.signOut)
        setSignedIn(false)
    }

    public func endAfterDeletion() async {
        calls.append(.endAfterDeletion)
        setSignedIn(false)
        notice = .accountDeleted
    }

    public func restoreIfNeeded() {
        if !isSignedIn, savedSession {
            setSignedIn(true)
        }
    }

    /// Sale y entra con otra cuenta, sin pasar por los proveedores.
    public func switchAccount() {
        generation += 2
        isSignedIn = true
    }

    private func setSignedIn(_ value: Bool) {
        generation += 1
        isSignedIn = value
    }
}

/// Un nonce fijo, para vistas previas y pruebas. Acepta cualquier token si `accepts` es `true`.
public struct FixedAppleNonces: AppleNonceProviding {
    public let nonce: AppleNonce
    public let accepts: Bool

    public init(nonce: AppleNonce = .sample, accepts: Bool = true) {
        self.nonce = nonce
        self.accepts = accepts
    }

    public func make() -> AppleNonce { nonce }

    public func matches(identityToken: String, nonce: AppleNonce) -> Bool { accepts }
}

public extension AppleNonce {
    /// `nonce` y su SHA-256.
    static let sample = AppleNonce(raw: "nonce", hashed: "78377b525757b494427f89014f97d79928f3938d14eb51e20fb5dec9834eb304")
}

// MARK: - View models de ejemplo

public extension MoreViewModel {
    static func preview(
        repository: any AccountRepository = FakeAccountRepository(),
        signedIn: Bool = true,
        legalTexts: LegalTexts? = RemoteConfig.sample.texts
    ) -> MoreViewModel {
        MoreViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: signedIn),
            version: "1.0.0",
            legalTexts: { legalTexts }
        )
    }
}

public extension SignInViewModel {
    static func preview(providers: [SignInProvider] = [.apple, .google], allowsDevToken: Bool = true) -> SignInViewModel {
        SignInViewModel(
            session: FakeAccountSession(isSignedIn: false, providers: providers),
            nonces: FixedAppleNonces(),
            allowsDevToken: allowsDevToken
        )
    }
}

public extension CompleteProfileViewModel {
    /// Una cuenta recién creada, sin nombre.
    static func preview(suggestedName: String? = nil) -> CompleteProfileViewModel {
        let me = Me(
            personId: Me.sample.personId,
            name: "",
            email: Me.sample.email,
            phone: nil,
            language: .es,
            hasStaffAccess: false,
            hasPanelAccess: false
        )
        return CompleteProfileViewModel(
            repository: FakeAccountRepository(me: me),
            session: FakeAccountSession(isSignedIn: true, suggestedName: suggestedName),
            now: { Sample.now }
        )
    }
}

public extension AccountViewModel {
    static func preview(
        deletion: AccountDeletion = .deleted,
        signedIn: Bool = true
    ) -> AccountViewModel {
        AccountViewModel(
            repository: FakeAccountRepository(deletion: deletion),
            session: FakeAccountSession(isSignedIn: signedIn),
            now: { Sample.now }
        )
    }
}

public extension StaffWelcomeViewModel {
    /// - Parameter staff: si la cuenta tiene permisos de servidor.
    static func preview(
        signedIn: Bool = true,
        staff: Bool = true,
        permission: NotificationPermission = .notDetermined
    ) -> StaffWelcomeViewModel {
        let me = Me.sample
        let account = Me(
            personId: me.personId,
            name: me.name,
            email: me.email,
            phone: me.phone,
            birthDate: me.birthDate,
            language: me.language,
            hasStaffAccess: staff,
            hasPanelAccess: me.hasPanelAccess
        )
        return StaffWelcomeViewModel(
            repository: FakeAccountRepository(me: account),
            session: FakeAccountSession(isSignedIn: signedIn),
            permissions: FixedNotificationPermissions(permission),
            now: { Sample.now }
        )
    }
}
