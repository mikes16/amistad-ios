import AmistadAPI
import Foundation

/// Lo que cada app declara en su Info.plist (lo llena `project.yml`).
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

    static var apiURL: URL {
        url(forKey: "AmistadAPIURL") ?? URL(string: "https://api.somosamistad.org/graphql")!
    }

    /// El sitio público: lo que se comparte al invitar.
    static var siteURL: URL {
        url(forKey: "AmistadSiteURL") ?? URL(string: "https://somosamistad.org")!
    }

    private static func url(forKey key: String) -> URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: text), url.scheme != nil else {
            return nil
        }
        return url
    }
}

/// Convierte un texto de la API en dirección, si lo es.
func webURL(_ text: String?) -> URL? {
    guard let text, !text.isEmpty, let url = URL(string: text), url.scheme != nil else {
        return nil
    }
    return url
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
