import Foundation

/// La configuración remota de la app. La trae Inicio y la usa toda la app (funciones encendidas, textos legales).
///
/// La API también manda `settings` (ajustes libres en JSON), el orden de las secciones de Inicio y el teléfono de
/// soporte; la app no usa ninguno, así que no se piden. Cuando una pantalla necesite uno, se pide y se agrega aquí.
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

/// Lo que la API dice de toda la app: mantenimiento y la regla de versión. Lo trae la configuración (Inicio en Amistad,
/// y la operación propia y pequeña `ServiceStatus` de las dos apps).
public struct ServiceStatus: Hashable, Sendable {
    public let maintenance: Maintenance
    /// `nil` si la llamada no trae app y plataforma válidas.
    public let update: AppUpdate?
    /// El aviso de privacidad y los términos que fijó el panel (en Servidores, la única configuración que llega).
    public let texts: LegalTexts?
    /// El orden en que salió la petición que la trajo (el de su `GateSignal`), para que la compuerta sepa si es más
    /// nueva o más vieja que lo que avisaron las respuestas. `nil` sin él (vistas previas y pruebas): cuenta como lo
    /// más nuevo que se había visto al llegar.
    public let requestOrder: UInt64?

    public init(maintenance: Maintenance, update: AppUpdate?, texts: LegalTexts? = nil, requestOrder: UInt64? = nil) {
        self.maintenance = maintenance
        self.update = update
        self.texts = texts
        self.requestOrder = requestOrder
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

    /// El enlace a la tienda, si es una dirección que se puede abrir sin riesgo.
    public var storeLink: URL? { storeUrl.flatMap(Self.storeLink) }

    /// Un enlace a la tienda como lo escribió el panel o la llave de la app: solo `https` (o `itms-apps`) a un servidor
    /// de Apple (`apps.apple.com`, `itunes.apple.com`, `testflight.apple.com`); cualquier otra cosa no se abre.
    public static func storeLink(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), ["https", "itms-apps"].contains(scheme),
              let host = url.host?.lowercased(), host == "apple.com" || host.hasSuffix(".apple.com") else {
            return nil
        }
        return url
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

/// Un atajo de «Conoce Amistad»: a dónde lleva y cómo se llama.
public struct HomeShortcut: Hashable, Sendable {
    /// Una dirección (con o sin esquema) o una ruta del sitio, como la escribió el panel.
    public let link: String
    public let label: LocalizedText

    public init(link: String, label: LocalizedText) {
        self.link = link
        self.label = label
    }
}

/// Lo que el panel fija de Inicio. La API también manda el orden de las secciones; esta versión usa el suyo.
public struct HomeConfig: Hashable, Sendable {
    public let shortcuts: [HomeShortcut]

    public init(shortcuts: [HomeShortcut]) {
        self.shortcuts = shortcuts
    }
}

public struct LegalTexts: Hashable, Sendable {
    public let privacyUrl: String?
    public let termsUrl: String?

    public init(privacyUrl: String?, termsUrl: String?) {
        self.privacyUrl = privacyUrl
        self.termsUrl = termsUrl
    }
}
