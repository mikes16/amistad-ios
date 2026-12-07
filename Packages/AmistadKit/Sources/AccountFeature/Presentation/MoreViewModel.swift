import AmistadCore
import Foundation
import Observation

/// «Más»: mi cuenta, avisos y notificaciones, y los textos legales.
@MainActor
@Observable
public final class MoreViewModel {
    /// Mi cuenta, si hay sesión y ya llegó. Si no se pudo cargar, la fila dice «Mi cuenta».
    public private(set) var me: Me?
    /// La versión de la app, como la pide la API.
    public let version: String

    private let repository: any AccountRepository
    private let session: any AccountSession
    private let legalTexts: @MainActor () -> LegalTexts?

    /// - Parameter legalTexts: los textos legales de la última configuración remota; `nil` si todavía no llega.
    public init(
        repository: any AccountRepository,
        session: any AccountSession,
        version: String,
        legalTexts: @escaping @MainActor () -> LegalTexts?
    ) {
        self.repository = repository
        self.session = session
        self.version = version
        self.legalTexts = legalTexts
    }

    public var isSignedIn: Bool { session.isSignedIn }

    /// La fila de mi cuenta, con sesión. Lleva a «Mi cuenta».
    public var account: AccountSummary? {
        guard session.isSignedIn else { return nil }
        return me.map(AccountSummary.init) ?? .placeholder
    }

    /// Aviso de privacidad y términos. `nil` mientras no llega la configuración.
    public var legal: LegalLinks? {
        legalTexts().map { LegalLinks(privacyURL: webURL($0.privacyUrl), termsURL: webURL($0.termsUrl)) }
    }

    /// Se llama al abrir la pantalla y cada vez que cambia la sesión.
    public func load() async {
        if session.isSignedIn {
            if let loaded = try? await repository.me() {
                me = loaded
            }
        } else {
            me = nil
        }
    }
}

/// La fila de mi cuenta.
public struct AccountSummary: Equatable, Sendable {
    public let title: String
    public let subtitle: String?
    /// El nombre del que salen las iniciales del avatar.
    public let avatarName: String

    init(_ me: Me) {
        title = me.name.isEmpty ? "Mi cuenta" : me.name
        subtitle = me.email ?? me.phone
        avatarName = me.name.isEmpty ? "A" : me.name
    }

    private init(title: String, subtitle: String?, avatarName: String) {
        self.title = title
        self.subtitle = subtitle
        self.avatarName = avatarName
    }

    /// Mientras llegan mis datos, o si no se pudieron cargar.
    static let placeholder = AccountSummary(title: "Mi cuenta", subtitle: nil, avatarName: "A")
}

/// Las ligas legales que manda la configuración remota.
public struct LegalLinks: Equatable, Sendable {
    public let privacyURL: URL?
    public let termsURL: URL?
}
