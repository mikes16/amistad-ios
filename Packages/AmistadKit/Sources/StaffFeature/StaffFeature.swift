import AmistadAPI
import Foundation

/// Servidores: la entrada (sin sesión, sin permisos con «Pedir acceso», con permisos), «Hoy», mis eventos, la
/// pantalla de un evento según mis permisos y la lista de asistentes guardada en el teléfono, con su búsqueda.
///
/// Hacia la app: los protocolos del dominio (`StaffRepository`, `RosterRepository`, `RosterStore`,
/// `StaffAccountRepository`), las reglas de la lista guardada (`OfflineRosters`), los view models y pantallas de la
/// presentación, el repositorio real (`liveRepository(api:)`) y el almacén en archivos (`rosterStore(directory:)`).
/// Mi cuenta (para decir con cuál entré) la da la app, con Cuenta.
public enum StaffFeature {
    public static func liveRepository(api: GraphQLClient) -> any StaffRepository & RosterRepository {
        GraphQLStaffRepository(api: api)
    }

    /// Las listas guardadas en archivos dentro de `directory` (la app le da `Application Support/Rosters`).
    public static func rosterStore(directory: URL) -> any RosterStore {
        FileRosterStore(directory: directory)
    }
}
