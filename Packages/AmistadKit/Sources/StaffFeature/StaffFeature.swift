import AmistadAPI
import AmistadCore
import Foundation

/// Servidores: la entrada (sin sesión, sin permisos con «Pedir acceso», con permisos), «Hoy», mis eventos, la
/// pantalla de un evento según mis permisos y la lista de asistentes guardada en el teléfono, con su búsqueda.
///
/// Hacia la app: los protocolos del dominio (`StaffRepository`, `RosterRepository`, `RosterStore`,
/// `StaffProfileStore`, `StaffAccountRepository`), las reglas de lo guardado (`OfflineRosters`, `OfflineProfile`),
/// los view models y pantallas de la presentación, el repositorio real (`liveRepository(api:)`) y los almacenes en
/// archivos (`rosterStore(directory:)`, `profileStore(directory:)`).
/// Mi cuenta (para decir con cuál entré) la da la app, con Cuenta.
public enum StaffFeature {
    public static func liveRepository(api: GraphQLClient) -> any StaffRepository & RosterRepository {
        GraphQLStaffRepository(api: api)
    }

    /// Las listas guardadas en archivos dentro de `directory` (la app le da `Application Support/Rosters`).
    public static func rosterStore(directory: URL) -> any RosterStore {
        FileRosterStore(files: ProtectedFiles(directory: directory))
    }

    /// Mis permisos guardados en un archivo dentro de `directory` (la app le da `Application Support/Staff`).
    public static func profileStore(directory: URL) -> any StaffProfileStore {
        FileProfileStore(files: ProtectedFiles(directory: directory))
    }
}
