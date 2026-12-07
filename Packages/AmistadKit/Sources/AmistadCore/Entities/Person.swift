import Foundation

/// La persona con sesión. La usan Inicio, Cuenta y Servidores.
public struct Me: Hashable, Sendable {
    public let personId: String
    /// Vacío hasta que la persona lo captura.
    public let name: String
    public let email: String?
    public let phone: String?
    public let language: String
    public let hasStaffAccess: Bool
    public let hasPanelAccess: Bool

    public init(
        personId: String,
        name: String,
        email: String?,
        phone: String?,
        language: String,
        hasStaffAccess: Bool,
        hasPanelAccess: Bool
    ) {
        self.personId = personId
        self.name = name
        self.email = email
        self.phone = phone
        self.language = language
        self.hasStaffAccess = hasStaffAccess
        self.hasPanelAccess = hasPanelAccess
    }

    /// El nombre de pila, para saludar.
    public var firstName: String {
        name.split(separator: " ").first.map(String.init) ?? ""
    }
}
