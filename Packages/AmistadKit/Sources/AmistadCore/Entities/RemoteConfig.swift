import Foundation

/// La configuración remota de la app. La trae Inicio y la usa toda la app (funciones encendidas, textos legales).
///
/// La API también manda `settings` (ajustes libres en JSON); la app todavía no usa ninguno, así que el
/// dominio no los lleva. Cuando una pantalla necesite uno, se agrega aquí con su tipo.
public struct RemoteConfig: Hashable, Sendable {
    /// Huella de la configuración: cambia cuando cambia algo.
    public let version: Int
    public let maintenance: Maintenance
    /// `nil` si la llamada no trae app y plataforma válidas.
    public let update: AppUpdate?
    public let features: Features
    public let home: HomeConfig
    public let texts: LegalTexts

    public init(
        version: Int,
        maintenance: Maintenance,
        update: AppUpdate?,
        features: Features,
        home: HomeConfig,
        texts: LegalTexts
    ) {
        self.version = version
        self.maintenance = maintenance
        self.update = update
        self.features = features
        self.home = home
        self.texts = texts
    }
}

public struct Maintenance: Hashable, Sendable {
    public let active: Bool
    public let message: LocalizedText?

    public init(active: Bool, message: LocalizedText?) {
        self.active = active
        self.message = message
    }
}

public struct AppUpdate: Hashable, Sendable {
    public let required: Bool
    public let recommended: Bool
    public let minVersion: String
    public let recommendedVersion: String
    public let latestVersion: String
    public let remindAfterDays: Int
    public let storeUrl: String?
    public let message: LocalizedText?

    public init(
        required: Bool,
        recommended: Bool,
        minVersion: String,
        recommendedVersion: String,
        latestVersion: String,
        remindAfterDays: Int,
        storeUrl: String?,
        message: LocalizedText?
    ) {
        self.required = required
        self.recommended = recommended
        self.minVersion = minVersion
        self.recommendedVersion = recommendedVersion
        self.latestVersion = latestVersion
        self.remindAfterDays = remindAfterDays
        self.storeUrl = storeUrl
        self.message = message
    }
}

/// Funciones encendidas. Una función apagada desaparece de la app.
public struct Features: Hashable, Sendable {
    public let familySharing: Bool
    public let giving: Bool
    public let groups: Bool
    public let guestRegistration: Bool
    public let registration: Bool
    public let wallet: Bool

    public init(familySharing: Bool, giving: Bool, groups: Bool, guestRegistration: Bool, registration: Bool, wallet: Bool) {
        self.familySharing = familySharing
        self.giving = giving
        self.groups = groups
        self.guestRegistration = guestRegistration
        self.registration = registration
        self.wallet = wallet
    }
}

public struct HomeShortcut: Hashable, Sendable {
    public let icon: String
    public let link: String
    public let label: LocalizedText

    public init(icon: String, link: String, label: LocalizedText) {
        self.icon = icon
        self.link = link
        self.label = label
    }
}

public struct HomeConfig: Hashable, Sendable {
    /// Secciones de Inicio, en el orden que fijó el panel.
    public let sections: [String]
    public let shortcuts: [HomeShortcut]

    public init(sections: [String], shortcuts: [HomeShortcut]) {
        self.sections = sections
        self.shortcuts = shortcuts
    }
}

public struct LegalTexts: Hashable, Sendable {
    public let privacyUrl: String?
    public let termsUrl: String?
    public let supportPhone: String?

    public init(privacyUrl: String?, termsUrl: String?, supportPhone: String?) {
        self.privacyUrl = privacyUrl
        self.termsUrl = termsUrl
        self.supportPhone = supportPhone
    }
}
