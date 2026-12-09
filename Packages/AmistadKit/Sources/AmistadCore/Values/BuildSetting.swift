import Foundation

/// Una llave de compilación como llega al `Info.plist` (`Config/*.xcconfig` → `project.yml`).
///
/// Vacía (`nil`) si no se llenó, si solo tiene espacios o si trae el marcador del ejemplo (`<proyecto>`, `<pk_…>`, de
/// `Config/Local.example.xcconfig` copiado sin llenar): así una llave de ejemplo cuenta como que falta, en Debug y en
/// Release (`scripts/check_release.py` aplica la misma regla).
public enum BuildSetting {
    /// El texto de la llave, sin espacios, o `nil` si falta.
    public static func value(_ raw: Any?) -> String? {
        guard let text = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !isPlaceholder(text) else { return nil }
        return text
    }

    /// Trae un marcador del ejemplo: `<…>` o `…`.
    public static func isPlaceholder(_ text: String) -> Bool {
        text.contains("<") || text.contains(">") || text.contains("…")
    }

    /// Una dirección web (`https` o `http`) con servidor, o `nil`. `https:` sola no lo es: un `//` escrito tal cual en
    /// un `.xcconfig` corta el resto del valor (se escribe `https:/$()/…`).
    public static func webURL(_ raw: Any?) -> URL? {
        guard let text = value(raw), let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), url.host?.isEmpty == false else { return nil }
        return url
    }

    /// Una dirección con su esquema (también uno propio de la app, `org.somosamistad.amistad://auth-callback`), o `nil`.
    public static func url(_ raw: Any?) -> URL? {
        guard let text = value(raw), let url = URL(string: text), url.scheme?.isEmpty == false else { return nil }
        return url
    }
}
