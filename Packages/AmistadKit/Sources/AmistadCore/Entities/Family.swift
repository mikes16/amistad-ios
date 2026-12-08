import Foundation

/// Una persona de mi familia. La usan Registro (quién va a un evento) y Familia («Mi familia»): cada una la pide
/// con su propia operación, con lo que necesita.
public struct FamilyMember: Identifiable, Hashable, Sendable {
    /// `adult` puede tener cuenta; `child` no (solo nombre y fecha de nacimiento).
    public enum Role: String, Sendable {
        case adult, child, unknown
    }

    /// Parentesco respecto a quien creó la familia.
    public enum Relationship: String, Sendable {
        case child, other, parent, relative, sibling, spouse, unknown
        /// Quien creó la familia. Nadie más puede tenerlo: la API lo rechaza al agregar o editar.
        case founder = "self"
    }

    public let personId: String
    public let name: String
    public let role: Role
    public let relationship: Relationship
    public let birthDate: CalendarDay?
    /// Soy yo: la persona de la cuenta con la que entré.
    public let isMe: Bool

    public init(personId: String, name: String, role: Role, relationship: Relationship, birthDate: CalendarDay?, isMe: Bool) {
        self.personId = personId
        self.name = name
        self.role = role
        self.relationship = relationship
        self.birthDate = birthDate
        self.isMe = isMe
    }

    public var id: String { personId }
}

public extension FamilyMember.Relationship {
    /// Cómo se dice junto al nombre: «Cónyuge», «Hijo o hija»… `nil` para quien creó la familia, para «otro» y para
    /// lo que esta versión de la app no conoce: ahí no se dice nada.
    var title: String? {
        switch self {
        case .spouse: "Cónyuge"
        case .child: "Hijo o hija"
        case .parent: "Papá o mamá"
        case .sibling: "Hermano o hermana"
        case .relative: "Familiar"
        case .founder, .other, .unknown: nil
        }
    }
}

public extension CalendarDay {
    /// Los años cumplidos el día `today` (los dos en la hora de la iglesia). 0 si `today` es antes.
    func age(on today: CalendarDay) -> Int {
        let years = today.year - year
        let hadBirthday = (today.month, today.day) >= (month, day)
        return max(0, hadBirthday ? years : years - 1)
    }
}
