import AccountFeature
import AmistadAPI
import AmistadCore
import Foundation

/// Lo que cada app declara en su Info.plist (lo llena `project.yml` con las llaves de `Config/*.xcconfig`). Una llave
/// vacía o con el marcador del ejemplo (`<…>`) cuenta como que falta (`BuildSetting`).
enum AppInfo {
    /// Qué app es: `amistad` o `servidores`.
    static var app: ClientApp {
        let raw = Bundle.main.object(forInfoDictionaryKey: "AmistadApp") as? String
        return raw.flatMap(ClientApp.init(rawValue:)) ?? .amistad
    }

    /// Versión como la pide la API: `MAJOR.MINOR.PATCH`.
    static var version: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        let parts = raw.split(separator: ".").map(String.init) + ["0", "0", "0"]
        return parts.prefix(3).joined(separator: ".")
    }

    /// La API (`AMISTAD_API_URL`); sin escribir, la de producción. Escrita pero ilegible (un `//` crudo en un
    /// `.xcconfig` deja `http:`): en Debug la app se detiene y lo dice, nunca usa producción en silencio; un Release así
    /// no pasa `scripts/check_release.py`.
    static var apiURL: URL {
        let production = URL(string: "https://api.somosamistad.org/graphql")!
        switch BuildSetting.requiredWebURL(Bundle.main.object(forInfoDictionaryKey: "AmistadAPIURL"), key: "AMISTAD_API_URL") {
        case .success(let url):
            return url ?? production
        case .failure(let unreadable):
            #if DEBUG
            preconditionFailure(unreadable.message)
            #else
            return production
            #endif
        }
    }

    /// El sitio público: lo que se comparte al invitar.
    static var siteURL: URL {
        webURL(forKey: "AmistadSiteURL") ?? URL(string: "https://somosamistad.org")!
    }

    /// El aviso de privacidad y los términos de la app (`AMISTAD_PRIVACY_URL`, por omisión `<sitio>/privacidad`, y
    /// `AMISTAD_TERMS_URL`, vacía = sin términos). Los del servidor, cuando llegan, mandan (`LegalLinks.resolve`).
    static var legal: LegalLinks {
        LegalLinks.app(
            privacy: Bundle.main.object(forInfoDictionaryKey: "AmistadPrivacyURL") as? String,
            terms: Bundle.main.object(forInfoDictionaryKey: "AmistadTermsURL") as? String,
            site: siteURL
        )
    }

    /// La página de la app en la tienda (`AMISTAD_STORE_URL`), para «Actualiza la app» cuando el servidor no manda la
    /// suya. Vacía hasta que la app tenga su ficha: entonces la pantalla dice dónde buscarla.
    static var storeURL: URL? {
        nonEmpty(forKey: "AmistadStoreURL").flatMap(AppUpdate.storeLink)
    }

    /// En compilaciones de desarrollo se puede entrar con un token `dev:<uuid>` contra una API local que
    /// tenga `AUTH_DEV_TOKENS=true`. En las de la tienda, no.
    static var allowsDevToken: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// El proyecto de Supabase Auth (`SUPABASE_URL` en `project.yml`). `nil` mientras no se configure: sin
    /// él la app no ofrece Apple ni Google.
    static var supabaseURL: URL? {
        webURL(forKey: "SupabaseURL")
    }

    /// La llave pública (`anon`) de ese proyecto (`SUPABASE_ANON_KEY` en `project.yml`). Vacía si falta.
    static var supabaseAnonKey: String {
        nonEmpty(forKey: "SupabaseAnonKey") ?? ""
    }

    /// La llave publicable de Stripe (`STRIPE_PUBLISHABLE_KEY` en `project.yml`). `nil` mientras no se configure:
    /// sin ella Amistad no cobra con tarjeta. Solo Amistad la tiene.
    static var stripePublishableKey: String? {
        nonEmpty(forKey: "StripePublishableKey")
    }

    /// El Merchant ID de Apple Pay (`APPLE_PAY_MERCHANT_ID`). `nil` mientras no se configure: sin él la hoja de
    /// pago no ofrece Apple Pay.
    static var applePayMerchantID: String? {
        nonEmpty(forKey: "ApplePayMerchantID")
    }

    /// A dónde vuelve el banco después de autenticar un pago con tarjeta: `<bundle id>://stripe-redirect`.
    static var stripeReturnURL: URL? {
        url(forKey: "AmistadStripeReturnURL")
    }

    /// A dónde vuelve la hoja web de Google al terminar: `<bundle id>://auth-callback`.
    static var authCallbackURL: URL? {
        url(forKey: "AmistadAuthCallback")
    }

    private static func nonEmpty(forKey key: String) -> String? {
        BuildSetting.value(Bundle.main.object(forInfoDictionaryKey: key))
    }

    private static func webURL(forKey key: String) -> URL? {
        BuildSetting.webURL(Bundle.main.object(forInfoDictionaryKey: key))
    }

    private static func url(forKey key: String) -> URL? {
        BuildSetting.url(Bundle.main.object(forInfoDictionaryKey: key))
    }
}

/// Id de esta instalación: se genera una vez y no cambia. Con él la API reconoce el teléfono.
enum Installation {
    static var id: String {
        let key = "installation-id"
        if let stored = UserDefaults.standard.string(forKey: key) {
            return stored
        }
        let fresh = UUID().uuidString.lowercased()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
}
