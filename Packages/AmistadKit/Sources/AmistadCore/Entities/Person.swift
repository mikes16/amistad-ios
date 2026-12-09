import Foundation

/// La persona con sesión. La usan Inicio, Cuenta y Servidores.
public struct Me: Hashable, Sendable {
    public let personId: String
    /// Vacío hasta que la persona lo captura.
    public let name: String
    public let email: String?
    public let phone: String?
    /// `nil` si no la ha capturado, o si la operación que trajo a la persona no la pide (Inicio no la pide).
    public let birthDate: CalendarDay?

    public init(personId: String, name: String, email: String?, phone: String?, birthDate: CalendarDay? = nil) {
        self.personId = personId
        self.name = name
        self.email = email
        self.phone = phone
        self.birthDate = birthDate
    }

    /// El nombre de pila, para saludar.
    public var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? ""
    }

    /// Le falta el nombre: la app pide completar el perfil antes de seguir.
    public var needsProfile: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
