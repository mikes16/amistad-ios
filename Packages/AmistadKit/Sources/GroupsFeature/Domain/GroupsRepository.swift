import AmistadCore
import Foundation

/// El directorio de grupos, el detalle de uno y pedir unirse.
public protocol GroupsRepository: Sendable {
    /// El directorio, por nombre. Con `filter`, solo de un tipo o de una zona.
    func groups(after cursor: String?, filter: GroupFilter) async throws -> Page<GroupSummary>
    /// Un grupo activo; `not_found` si ya no existe o no está activo.
    func group(id: GroupSummary.ID) async throws -> GroupDetail
    /// Pide unirse a un grupo con mi sesión: la API toma nombre y celular de mi perfil, y lo que se manda aquí
    /// solo llena lo que al perfil le falta (un celular del perfil que no cumple la regla, la API no lo usa). Devuelve
    /// el mensaje para mostrar (el mismo aunque ya hubiera una solicitud pendiente). Sin un celular que sirva, ni en el
    /// perfil ni en lo que se manda, lanza `JoinPhoneRejected`; sin sesión, `unauthenticated`.
    func requestToJoin(groupId: GroupSummary.ID, name: String?, phone: String?) async throws -> String
}

/// La API no aceptó la solicitud por el celular (`validation_failed` en `input.phone`): no hay uno que sirva, ni en mi
/// perfil ni en lo que se mandó. Con su mensaje, para mostrarlo junto al campo.
public struct JoinPhoneRejected: Error, Hashable, Sendable {
    public let message: String

    public init(message: String) {
        self.message = message
    }
}

extension JoinPhoneRejected: AppErrorConvertible {
    public var appError: AppError { AppError(.failed, code: "validation_failed") }
}

/// Lo que se muestra de mi perfil al pedir unirse: con quien dirige el grupo se comparten mi nombre y mi celular.
public protocol JoinProfileRepository: Sendable {
    func me() async throws -> Me
}

/// Los filtros del directorio. `nil`: todos.
public struct GroupFilter: Hashable, Sendable {
    public var type: GroupType?
    /// Una zona como la escribió el panel; la API la compara sin distinguir mayúsculas.
    public var zone: String?

    public init(type: GroupType? = nil, zone: String? = nil) {
        self.type = type
        self.zone = zone
    }

    public static let all = GroupFilter()
}

/// Un grupo completo: lo del directorio y su descripción. Sin datos de contacto: la API no los da.
public struct GroupDetail: Hashable, Sendable {
    public let group: GroupSummary
    public let description: LocalizedText?

    public init(group: GroupSummary, description: LocalizedText?) {
        self.group = group
        self.description = description
    }
}
