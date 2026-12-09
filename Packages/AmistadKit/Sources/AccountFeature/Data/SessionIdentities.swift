import Foundation

/// Las identidades de una cuenta, leídas del usuario de la sesión de Supabase con la forma con que lo guarda y lo
/// manda su servicio (el JSON de GoTrue, en snake_case):
///
/// - `identities`: cada una con su `provider` (`apple`, `google`…), su `id` (el identificador del proveedor; en Apple,
///   el `sub` de su Apple ID) y `identity_data.sub`;
/// - `app_metadata`: `provider` (con la que se creó la cuenta) y `providers` (todas), que es lo que la API lee del token.
///
/// Se juntan las de las dos partes: una cuenta que ligó Apple después la trae en las dos, pero basta con una. Lo que no
/// se entiende (una identidad sin proveedor, un proveedor que esta versión no conoce, un valor que no es texto) se
/// ignora sin tirar lo demás; un JSON que no se entiende da ninguna identidad, como sin sesión.
enum SessionIdentities {
    static func read(_ data: Data) -> AccountIdentities {
        guard let user = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .none }
        var names = Set<String>()
        var appleUserIds = Set<String>()
        for case let identity as [String: Any] in user["identities"] as? [Any] ?? [] {
            guard let provider = identity["provider"] as? String else { continue }
            names.insert(provider)
            guard provider == SignInProvider.apple.rawValue else { continue }
            if let id = identity["id"] as? String, !id.isEmpty {
                appleUserIds.insert(id)
            }
            if let sub = (identity["identity_data"] as? [String: Any])?["sub"] as? String, !sub.isEmpty {
                appleUserIds.insert(sub)
            }
        }
        if let metadata = user["app_metadata"] as? [String: Any] {
            if let provider = metadata["provider"] as? String {
                names.insert(provider)
            }
            for case let provider as String in metadata["providers"] as? [Any] ?? [] {
                names.insert(provider)
            }
        }
        return AccountIdentities(providers: Set(names.compactMap(SignInProvider.init(rawValue:))), appleUserIds: appleUserIds)
    }
}
