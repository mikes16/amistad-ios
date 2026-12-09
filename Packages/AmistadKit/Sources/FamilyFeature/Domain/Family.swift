import AmistadCore
import Foundation

// Mi familia: quiénes la forman, agregar y corregir a quien no tiene cuenta, quitarlo, invitar a otro adulto a unir
// su cuenta, aceptar una invitación y salir. Las reglas las pone la API (`family.service.ts`): solo un adulto puede
// tener cuenta, un hijo pide fecha de nacimiento, nadie más que quien creó la familia es `self`, y solo los adultos
// la administran. A quien tiene cuenta no se le edita ni se le quita: solo esa persona cambia sus datos o sale.

/// Mi familia, como la ve «Mi familia».
public struct Family: Hashable, Sendable {
    /// Un miembro: la persona, si tiene cuenta y su invitación vigente.
    public struct Member: Identifiable, Hashable, Sendable {
        public let person: FamilyMember
        /// Tiene cuenta (solo un adulto puede tenerla): no se edita ni se quita desde aquí.
        public let hasAccount: Bool
        /// La invitación vigente de un adulto sin cuenta, si tiene.
        public let invitation: Invitation?

        public init(person: FamilyMember, hasAccount: Bool, invitation: Invitation?) {
            self.person = person
            self.hasAccount = hasAccount
            self.invitation = invitation
        }

        public var id: String { person.personId }
        public var personId: String { person.personId }
        public var name: String { person.name }
        public var isMe: Bool { person.isMe }

        /// Se edita o se quita desde aquí: no tiene cuenta. Yo siempre tengo (mis datos se cambian en «Mi cuenta»).
        public var isEditable: Bool { !hasAccount }

        /// Se le puede invitar a unir su cuenta: un adulto sin cuenta.
        public var isInvitable: Bool { isEditable && person.role == .adult }

        /// La misma persona con otra invitación (o sin ninguna).
        public func with(invitation: Invitation?) -> Member {
            Member(person: person, hasAccount: hasAccount, invitation: invitation)
        }
    }

    /// Una invitación vigente: para cancelarla y para decir hasta cuándo sirve.
    public struct Invitation: Hashable, Sendable {
        public let id: String
        public let expiresAt: Date

        public init(id: String, expiresAt: Date) {
            self.id = id
            self.expiresAt = expiresAt
        }
    }

    public let id: String
    /// Primero los adultos, en orden de alta (como los da la API).
    public let members: [Member]

    public init(id: String, members: [Member]) {
        self.id = id
        self.members = members
    }

    /// La misma familia con otra lista de miembros.
    public func with(members: [Member]) -> Family {
        Family(id: id, members: members)
    }
}

/// Alguien sin cuenta que se agrega a mi familia.
public struct NewMember: Hashable, Sendable {
    public var name: String
    public var role: FamilyMember.Role
    public var relationship: FamilyMember.Relationship
    /// Obligatoria para un hijo.
    public var birthDate: CalendarDay?

    public init(name: String, role: FamilyMember.Role, relationship: FamilyMember.Relationship, birthDate: CalendarDay?) {
        self.name = name
        self.role = role
        self.relationship = relationship
        self.birthDate = birthDate
    }
}

/// Cambios a alguien sin cuenta. Lo que es `nil` no cambia.
public struct MemberChanges: Hashable, Sendable {
    /// Un dato que se puede borrar: no cambia (`nil`), toma un valor o se borra.
    public enum Edit<Value: Hashable & Sendable>: Hashable, Sendable {
        case set(Value)
        case clear
    }

    public var name: String?
    public var role: FamilyMember.Role?
    public var relationship: FamilyMember.Relationship?
    /// Borrarla no se puede a un hijo (la API lo rechaza).
    public var birthDate: Edit<CalendarDay>?

    public init(
        name: String? = nil,
        role: FamilyMember.Role? = nil,
        relationship: FamilyMember.Relationship? = nil,
        birthDate: Edit<CalendarDay>? = nil
    ) {
        self.name = name
        self.role = role
        self.relationship = relationship
        self.birthDate = birthDate
    }

    public var isEmpty: Bool {
        name == nil && role == nil && relationship == nil && birthDate == nil
    }
}

/// Un dato de un familiar que la API puede rechazar.
public enum MemberField: Hashable, Sendable {
    case name, role, relationship, birthDate
    /// La persona entera (tiene cuenta, soy yo, es un hijo y no se invita).
    case person
}

/// La API no aceptó uno o más datos (`validation_failed`): el mensaje de cada uno, para mostrarlo junto a él.
public struct MemberRejected: Error, Hashable, Sendable {
    public let fields: [MemberField: String]

    public init(fields: [MemberField: String]) {
        self.fields = fields
    }
}

extension MemberRejected: AppErrorConvertible {
    public var appError: AppError { AppError(.failed, code: "validation_failed") }
}

/// Lo que pasó al quitar a alguien.
public enum MemberRemoval: Hashable, Sendable {
    case removed
    /// Tiene lugar en eventos que no han terminado: hay que cancelarlo antes (`HasActiveRegistrations`).
    case blocked(ActivePlaces)
}

/// Los lugares que impiden quitar a alguien: los registros y las entradas en lista de espera, de eventos que no
/// han terminado.
public struct ActivePlaces: Hashable, Sendable {
    /// El texto de la API.
    public let message: String
    public let registrationIds: [String]
    public let waitlistEntryIds: [String]

    public init(message: String, registrationIds: [String], waitlistEntryIds: [String]) {
        self.message = message
        self.registrationIds = registrationIds
        self.waitlistEntryIds = waitlistEntryIds
    }
}

/// Una invitación recién creada. El enlace se entrega una sola vez: se comparte y no se guarda.
public struct CreatedInvitation: Hashable, Sendable {
    public let invitation: Family.Invitation
    public let link: URL

    public init(invitation: Family.Invitation, link: URL) {
        self.invitation = invitation
        self.link = link
    }
}

/// Lo que pasó al cancelar una invitación.
public enum InvitationCancellation: Hashable, Sendable {
    /// Cancelada (o ya lo estaba: cancelarla otra vez no hace nada).
    case cancelled
    /// Ya se usó: la persona ya unió su cuenta (`InvitationExpired`). El texto de la API.
    case alreadyUsed(String)
}

/// Lo que pasó al salir de la familia.
public enum LeaveOutcome: Hashable, Sendable {
    /// Salí: quedo en una familia propia. Los hijos y los registros se quedan donde se dieron de alta.
    case left
    /// Soy el único adulto con cuenta y hay más miembros (`LastAdultInFamily`). El texto de la API.
    case lastAdult(String)
}

/// Lo mínimo de una invitación para preguntar «¿Eres tú?». Pública: se ve sin sesión.
public struct InvitationPreview: Hashable, Sendable {
    /// Quién invita.
    public let inviterName: String
    /// Con qué nombre me dio de alta en su familia.
    public let invitedName: String
    public let expiresAt: Date
    /// Con sesión: cuántos registros vigentes de mi familia de ahora pasarían a verse en la que invita si acepto (0 si
    /// mi familia tiene más miembros: así no se puede aceptar). Sin sesión, `nil`.
    public let registrationsToShare: Int?

    public init(inviterName: String, invitedName: String, expiresAt: Date, registrationsToShare: Int? = nil) {
        self.inviterName = inviterName
        self.invitedName = invitedName
        self.expiresAt = expiresAt
        self.registrationsToShare = registrationsToShare
    }
}

/// Lo que pasó al aceptar una invitación.
public enum AcceptOutcome: Hashable, Sendable {
    /// Mi cuenta tomó el lugar de la persona invitada: la familia como quedó (sin marcar quién soy).
    case joined(Family)
    /// Ya soy de esa familia, o mi cuenta está en una familia con más miembros (`AlreadyInFamily`). El texto de la
    /// API.
    case alreadyInFamily(String)
    /// La persona invitada y yo tenemos lugar (o esperamos lugar) en el mismo evento (`AlreadyRegistered`).
    case alreadyRegistered(String)
    /// Venció, se canceló o ya se usó (`InvitationExpired`). El texto de la API.
    case expired(String)
}
