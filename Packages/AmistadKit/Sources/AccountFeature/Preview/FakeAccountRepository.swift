import AmistadCore
import Foundation
import Observation

/// Mi cuenta sin red, para vistas previas y pruebas.
public actor FakeAccountRepository: AccountRepository {
    private let account: Me
    private let error: AppError?

    public private(set) var requests = 0

    /// - Parameter failing: si es `true`, falla sin conexión.
    public init(me: Me = .sample, failing: Bool = false) {
        account = me
        error = failing ? AppError(.offline) : nil
    }

    public func me() async throws -> Me {
        requests += 1
        if let error { throw error }
        return account
    }
}

/// Una sesión en memoria: entra y sale sin guardar nada. Es `@Observable`, como la de la app, para que
/// las vistas previas cambien al entrar o salir.
@MainActor
@Observable
public final class FakeAccountSession: AccountSession {
    public private(set) var isSignedIn: Bool
    /// Los tokens con los que se entró, en orden.
    public private(set) var signedInTokens: [String] = []
    public private(set) var signOutCount = 0

    public init(isSignedIn: Bool = true) {
        self.isSignedIn = isSignedIn
    }

    public func signIn(token: String) async {
        signedInTokens.append(token)
        isSignedIn = true
    }

    public func signOut() async {
        signOutCount += 1
        isSignedIn = false
    }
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
    static func preview(allowsDevToken: Bool = true) -> SignInViewModel {
        SignInViewModel(session: FakeAccountSession(isSignedIn: false), allowsDevToken: allowsDevToken)
    }
}

public extension StaffWelcomeViewModel {
    static func preview(
        repository: any AccountRepository = FakeAccountRepository(),
        signedIn: Bool = true,
        permission: NotificationPermission = .notDetermined
    ) -> StaffWelcomeViewModel {
        StaffWelcomeViewModel(
            repository: repository,
            session: FakeAccountSession(isSignedIn: signedIn),
            permissions: FixedNotificationPermissions(permission),
            now: { Sample.now }
        )
    }
}
