import AmistadCore
import Foundation

/// Servidores en la API. Todo pide sesión; los permisos los revisa la API en cada llamada.
public protocol StaffRepository: Sendable {
    /// Mis permisos por evento, mis solicitudes y las llaves (`staffMe`).
    func me() async throws -> StaffProfile
    /// Los eventos de esa fecha (de la iglesia) donde tengo un permiso que la alcanza.
    func assignments(on date: CalendarDay) async throws -> [StaffAssignment]
    /// Un evento donde tengo permiso, entero (`staffEvent`): todos sus días y funciones dentro de mi alcance (también las
    /// canceladas), las reglas de la entrada, las formas de pago y los precios de taquilla. `permission_denied` sin
    /// permiso vigente; `not_found` si volvió a borrador.
    func event(id: String) async throws -> StaffAssignment
    /// Pedir entrar (sin evento) o un permiso en un evento. Si ya hay una pendiente igual, la API regresa esa.
    func requestAccess(eventId: String?, permission: StaffPermission?) async throws -> StaffAccessRequest
    /// Buscar en el servidor por nombre o celular (permiso Entrada), hasta 30.
    func search(eventId: String, query: String) async throws -> [RosterRegistration]
}

/// Todo Servidores en la API: lo que la app le da al contenedor.
public typealias StaffAPI = StaffRepository & RosterRepository & CheckinRepository & BoxOfficeRepository & TotalsRepository
    & TeamRepository

/// La lista de un evento por páginas (permiso Entrada). Sin `since`, la lista completa de registros vigentes; con
/// `since`, solo lo que cambió después (también cancelaciones y boletos anulados).
public protocol RosterRepository: Sendable {
    func roster(eventId: String, first: Int, after cursor: String?, since: Date?) async throws -> RosterPage
}

/// Mi cuenta, para decir con cuál entré (el correo). La da la app, con Cuenta: Servidores no la conoce.
public protocol StaffAccountRepository: Sendable {
    func me() async throws -> Me
}

/// La sesión, como la usa Servidores: además de saber cuál es, salir («Entrar con otra cuenta»). La da la app, con
/// Cuenta.
@MainActor
public protocol StaffAccountSession: SessionAccount {
    /// Se está cerrando la sesión (dando de baja el teléfono).
    var isSigningOut: Bool { get }
    func signOut() async
}

/// La API no aceptó lo que se pidió y dijo por qué (`validation_failed`): «Ese evento ya terminó.», «Escribe al
/// menos 2 letras.». El texto es para mostrarlo tal cual.
public struct StaffRejected: Error, Hashable, Sendable {
    /// El motivo principal (el del dato que importa, o el primero).
    public let message: String
    /// El motivo de cada dato, por su ruta como la escribió la app (`input.payment.reference`,
    /// `input.attendees.0.name`, `input.permissions.2.expiresAt`): se muestra junto a lo que marca.
    public let fields: [String: String]

    public init(message: String, fields: [String: String] = [:]) {
        self.message = message
        self.fields = fields
    }
}
