import Foundation
import Security

/// Guarda textos pequeños (el token de desarrollo) en el llavero del teléfono. La sesión de Supabase
/// también vive aquí, con el mismo servicio (`service`), pero la guarda el SDK.
enum Keychain {
    /// El servicio de los elementos de la app en el llavero: su identificador.
    static var service: String {
        Bundle.main.bundleIdentifier ?? "org.somosamistad"
    }

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        delete(account)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(attributes as CFDictionary, nil)
    }

    /// Borra el elemento. `true` si ya no está (se borró o no existía); `false` si el llavero no dejó
    /// tocarlo (por ejemplo, el teléfono no se ha desbloqueado desde que encendió).
    @discardableResult
    static func delete(_ account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
