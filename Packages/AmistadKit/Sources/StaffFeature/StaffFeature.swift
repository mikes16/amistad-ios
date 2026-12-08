import AmistadAPI
import AmistadCore
import Foundation

/// Servidores: la entrada (sin sesión, sin permisos con «Pedir acceso», con permisos), «Hoy», mis eventos, la
/// pantalla de un evento según mis permisos, la lista de asistentes guardada en el teléfono, con su búsqueda,
/// escanear en la puerta, con o sin señal, y (solo con red) la taquilla, los totales y el equipo.
///
/// Hacia la app: los protocolos del dominio (`StaffRepository`, `RosterRepository`, `CheckinRepository`,
/// `RosterStore`, `StaffProfileStore`, `ScanStore`, `PendingChargeStore`, `StaffAccountRepository`), las reglas de lo
/// guardado (`OfflineRosters`, `OfflineProfile`, `ScanQueue`, `PendingCharges`), los view models y pantallas de la
/// presentación, el repositorio real (`liveRepository(api:)`), los almacenes en archivos (`rosterStore(directory:)`,
/// `profileStore(directory:)`, `scanStore(directory:)`, `chargeStore(directory:)`) y la criptografía de los boletos
/// (`ticketCrypto`).
/// Mi cuenta (para decir con cuál entré) la da la app, con Cuenta.
public enum StaffFeature {
    public static func liveRepository(api: GraphQLClient) -> any StaffAPI {
        GraphQLStaffRepository(api: api)
    }

    /// Revisar firmas y huellas de los boletos sin red.
    public static var ticketCrypto: any TicketCrypto { SystemTicketCrypto() }

    /// Las entradas marcadas en archivos dentro de `directory` (la app le da `Application Support/Scans`).
    public static func scanStore(directory: URL) -> any ScanStore {
        FileScanStore(files: ProtectedFiles(directory: directory))
    }

    /// Las listas guardadas en archivos dentro de `directory` (la app le da `Application Support/Rosters`).
    public static func rosterStore(directory: URL) -> any RosterStore {
        FileRosterStore(files: ProtectedFiles(directory: directory))
    }

    /// Los cobros en puerta sin confirmar, en archivos dentro de `directory` (la app le da `Application Support/Charges`).
    /// Cuándo entró cada cuenta en este teléfono, en el `UserDefaults` que da la app.
    public static func accountPresence(defaults: UserDefaults) -> any AccountPresenceStore {
        DefaultsAccountPresence(defaults: defaults)
    }

    public static func chargeStore(directory: URL) -> any PendingChargeStore {
        FilePendingChargeStore(files: ProtectedFiles(directory: directory))
    }

    /// Mis permisos guardados en un archivo dentro de `directory` (la app le da `Application Support/Staff`).
    public static func profileStore(directory: URL) -> any StaffProfileStore {
        FileProfileStore(files: ProtectedFiles(directory: directory))
    }
}
