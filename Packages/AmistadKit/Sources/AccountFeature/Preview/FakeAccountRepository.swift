import AmistadCore
import Foundation
import Observation

/// Mi cuenta sin red, para vistas previas y pruebas. Guarda en memoria lo que se cambia.
public actor FakeAccountRepository: AccountRepository {
    private var account: Me
    private var error: (any Error)?
    private let deletion: AccountDeletion
    private var check: DeletionCheck?
    private var checkError: (any Error)?

    /// Cuántas veces se pidió `me`.
    public private(set) var requests = 0
    /// Los cambios que se guardaron, en orden.
    public private(set) var savedChanges: [ProfileChanges] = []
    /// El código de Apple de cada vez que se pidió borrar, en orden (`nil`: sin código).
    public private(set) var deletedWith: [AppleAuthorizationCode?] = []
    public var deleteRequests: Int { deletedWith.count }
    /// Cuántas veces se revisó si se puede borrar.
    public private(set) var checkRequests = 0

    /// - Parameters:
    ///   - failing: si es `true`, todo falla sin conexión.
    ///   - deletion: lo que contesta `deleteMe`.
    ///   - check: lo que contesta `deletionCheck`; `nil`: mi persona sin familia ni registros.
    public init(me: Me = .sample, failing: Bool = false, deletion: AccountDeletion = .deleted, check: DeletionCheck? = nil) {
        account = me
        error = failing ? AppError(.offline) : nil
        self.deletion = deletion
        self.check = check
    }

    /// Revisar si se puede borrar falla con esto (`nil`: ya no falla).
    public func setCheckFailure(_ error: (any Error)?) {
        checkError = error
    }

    /// Desde ahora falla (`nil`: ya no falla).
    public func setFailure(_ error: (any Error)?) {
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

    public func deleteMe(appleAuthorizationCode: AppleAuthorizationCode?) async throws -> AccountDeletion {
        deletedWith.append(appleAuthorizationCode)
        if let error { throw error }
        return deletion
    }

    public func deletionCheck() async throws -> DeletionCheck {
        checkRequests += 1
        if let checkError { throw checkError }
        return check ?? DeletionCheck(personId: account.personId, othersHaveAccount: [], registrations: [])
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
            birthDate: changes.birthDate.applied(to: birthDate)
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
    /// Las identidades de la cuenta: con Apple, borrarla pide confirmar con Apple.
    public var linkedIdentities: AccountIdentities
    public var identities: AccountIdentities { isSignedIn ? linkedIdentities : .none }
    public private(set) var calls: [Call] = []
    /// Si no es `nil`, entrar con Apple o Google falla con esto.
    public var signInError: SignInError?
    /// Si entrar con un token de desarrollo se permite.
    public var allowsDevToken = true
    /// Una sesión guardada que `restoreIfNeeded()` abre.
    public var savedSession = false
    /// Si no es `nil`, entrar con Google espera esto antes de terminar: las pruebas ven la pantalla trabajando.
    public var pendingSignIn: (@MainActor () async -> Void)?

    public init(
        isSignedIn: Bool = true,
        providers: [SignInProvider] = [.apple, .google],
        linkedProviders: Set<SignInProvider> = [.google],
        appleUserIds: Set<String> = ["apple.ana"],
        suggestedName: String? = nil
    ) {
        self.isSignedIn = isSignedIn
        self.providers = providers
        linkedIdentities = AccountIdentities(providers: linkedProviders, appleUserIds: linkedProviders.contains(.apple) ? appleUserIds : [])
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

    public func endAfterDeletion(appleAccessRemains: Bool) async {
        calls.append(.endAfterDeletion)
        setSignedIn(false)
        notice = appleAccessRemains ? .accountDeletedAppleAccessRemains : .accountDeleted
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
        legal: LegalLinks = .sample
    ) -> MoreViewModel {
        MoreViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: signedIn),
            version: "1.0.0",
            legal: { legal }
        )
    }
}

public extension SignInViewModel {
    static func preview(providers: [SignInProvider] = [.apple, .google], allowsDevToken: Bool = true) -> SignInViewModel {
        SignInViewModel(
            session: FakeAccountSession(isSignedIn: false, providers: providers),
            nonces: FixedAppleNonces(),
            allowsDevToken: allowsDevToken,
            legal: { .sample }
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
            phone: nil
        )
        return CompleteProfileViewModel(
            repository: FakeAccountRepository(me: me),
            session: FakeAccountSession(isSignedIn: true, suggestedName: suggestedName),
            now: { Sample.now }
        )
    }
}

public extension AccountViewModel {
    /// - Parameter linked: las identidades de la cuenta; con Apple, borrar pide confirmar con Apple.
    static func preview(
        deletion: AccountDeletion = .deleted,
        signedIn: Bool = true,
        linked: Set<SignInProvider> = [.google]
    ) -> AccountViewModel {
        AccountViewModel(
            repository: FakeAccountRepository(deletion: deletion),
            session: FakeAccountSession(isSignedIn: signedIn, linkedProviders: linked),
            now: { Sample.now }
        )
    }
}

public extension LegalLinks {
    /// El aviso de privacidad y los términos del sitio de ejemplo.
    static let sample = LegalLinks.resolve(
        server: RemoteConfig.sample.texts,
        app: .app(privacy: nil, terms: nil, site: URL(string: "https://somosamistad.org")!)
    )
}
