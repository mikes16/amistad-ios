import AmistadCore
import Foundation

/// Un dato opcional del perfil al guardar: se queda como está, se cambia o se borra.
public enum FieldChange<Value: Hashable & Sendable>: Hashable, Sendable {
    case keep
    case set(Value)
    case clear
}

/// Cambios a mi perfil. Lo que queda en `nil` o en `.keep` no se manda, y la API no lo toca.
public struct ProfileChanges: Hashable, Sendable {
    public var name: String?
    public var phone: FieldChange<String>
    public var birthDate: FieldChange<CalendarDay>
    public var language: Language?

    public init(
        name: String? = nil,
        phone: FieldChange<String> = .keep,
        birthDate: FieldChange<CalendarDay> = .keep,
        language: Language? = nil
    ) {
        self.name = name
        self.phone = phone
        self.birthDate = birthDate
        self.language = language
    }

    /// No hay nada que guardar.
    public var isEmpty: Bool {
        name == nil && phone == .keep && birthDate == .keep && language == nil
    }
}

/// Lo que pasó al pedir borrar la cuenta.
public enum AccountDeletion: Hashable, Sendable {
    /// La cuenta ya no existe; con ella se fueron los teléfonos registrados.
    case deleted
    /// No se puede mientras haya lugares vigentes en eventos que no han terminado: los míos y, si soy el
    /// último adulto con cuenta de mi familia, los de mi familia. Cuántos de cada uno.
    case blocked(registrations: Int, waitlistEntries: Int)
}
