import AmistadCore
import Foundation

// El equipo de un evento (permiso Coordinación): ver los permisos de quienes sirven y darlos o quitarlos, dentro de mi
// alcance. Reglas de la API (`modules/staff/staff-team.service.ts`): nunca Coordinación (la da la iglesia desde el
// panel), nunca mis propios permisos, solo dentro de mi alcance, y un permiso no puede vencer después que mi
// Coordinación. La API no da cómo buscar a alguien que todavía no está en el equipo: aquí solo se cambia a quien ya
// tiene algún permiso en el evento.

/// Un permiso de alguien del equipo, como lo veo yo.
public struct TeamGrant: Identifiable, Hashable, Sendable {
    public let id: String
    public let permission: StaffPermission
    public let dayId: String?
    public let sessionId: String?
    /// `nil`: no vence.
    public let expiresAt: Date?
    /// El vencimiento tal como lo mandó la API, para regresarlo igual si no se toca (la API compara el instante exacto:
    /// uno distinto lo quita y lo vuelve a dar).
    public let expiresAtText: String?
    public let expired: Bool
    /// Lo puedo cambiar: está dentro de mi alcance y no es Coordinación (lo decide la API).
    public let editable: Bool
    /// Quién lo dio (su nombre).
    public let grantedBy: String

    public init(
        id: String,
        permission: StaffPermission,
        dayId: String?,
        sessionId: String?,
        expiresAt: Date?,
        expiresAtText: String? = nil,
        expired: Bool,
        editable: Bool,
        grantedBy: String
    ) {
        self.id = id
        self.permission = permission
        self.dayId = dayId
        self.sessionId = sessionId
        self.expiresAt = expiresAt?.wholeMilliseconds
        self.expiresAtText = expiresAt == nil ? nil : expiresAtText
        self.expired = expired
        self.editable = editable
        self.grantedBy = grantedBy
    }
}

/// Alguien del equipo con sus permisos (los que puedo ver).
public struct TeamMember: Identifiable, Hashable, Sendable {
    public let personId: String
    public let name: String
    /// Soy yo: no puedo cambiar mis propios permisos.
    public let isMe: Bool
    public let grants: [TeamGrant]

    public var id: String { personId }

    public init(personId: String, name: String, isMe: Bool, grants: [TeamGrant]) {
        self.personId = personId
        self.name = name
        self.isMe = isMe
        self.grants = grants
    }
}

/// Un permiso como se manda al fijar el conjunto de alguien (`staffSetPermissions`).
public struct PermissionInput: Hashable, Sendable {
    public let permission: StaffPermission
    public let dayId: String?
    public let sessionId: String?
    /// `nil`: no vence.
    public let expiresAt: Date?
    /// El vencimiento como lo mandó la API, si no se tocó: se manda tal cual.
    public let expiresAtText: String?

    public init(permission: StaffPermission, dayId: String?, sessionId: String?, expiresAt: Date?, expiresAtText: String? = nil) {
        self.permission = permission
        self.dayId = dayId
        self.sessionId = sessionId
        self.expiresAt = expiresAt?.wholeMilliseconds
        self.expiresAtText = expiresAt == nil ? nil : expiresAtText
    }
}

/// El equipo de un evento en la API.
///
/// Lo que la API no acepta llega como `StaffRejected`, con el motivo de cada dato (`input.permissions.<i>.expiresAt`…).
public protocol TeamRepository: Sendable {
    /// Los permisos del equipo que puedo ver (los de todo el evento y los de mi alcance).
    func team(eventId: String) async throws -> [TeamMember]
    /// Fija el conjunto de permisos de una persona dentro de mi alcance: lo que no se manda (de lo que puedo cambiar)
    /// se quita. Lo que no puedo cambiar se queda como está. Regresa cómo quedó.
    func setPermissions(eventId: String, personId: String, permissions: [PermissionInput]) async throws -> TeamMember
    /// Las solicitudes de acceso pendientes del evento (Coordinación), de la más vieja a la más nueva.
    func accessRequests(eventId: String) async throws -> [TeamAccessRequest]
    /// Aprobar una solicitud dando estos permisos (de 1 a 20). Sin llave de idempotencia.
    func approve(requestId: String, permissions: [PermissionInput]) async throws -> AccessDecision
    /// Rechazar una solicitud. Sin llave de idempotencia.
    func reject(requestId: String) async throws -> AccessDecision
}

/// Una solicitud de acceso a un evento que coordino (`staffAccessRequests`).
public struct TeamAccessRequest: Identifiable, Hashable, Sendable {
    public let id: String
    public let personId: String
    public let name: String
    /// Quien pide tiene cuenta: sin cuenta no se le puede dar permiso (solo rechazar).
    public let hasAccount: Bool
    /// El permiso que pidió, si dijo cuál.
    public let permission: StaffPermission?
    public let status: StaffAccessRequest.Status
    public let createdAt: Date
    public let decidedAt: Date?

    public init(
        id: String,
        personId: String,
        name: String,
        hasAccount: Bool,
        permission: StaffPermission?,
        status: StaffAccessRequest.Status,
        createdAt: Date,
        decidedAt: Date?
    ) {
        self.id = id
        self.personId = personId
        self.name = name
        self.hasAccount = hasAccount
        self.permission = permission
        self.status = status
        self.createdAt = createdAt
        self.decidedAt = decidedAt
    }
}

/// Cómo terminó aprobar o rechazar una solicitud.
public enum AccessDecision: Hashable, Sendable {
    /// Aprobada, con cómo quedó la persona en el equipo.
    case approved(TeamAccessRequest, member: TeamMember)
    case rejected(TeamAccessRequest)
    /// Ya no estaba pendiente (la decidió alguien más, o se cerró al aprobar otra de la misma persona), con su estado.
    case notPending(StaffAccessRequest.Status, message: String)
}
