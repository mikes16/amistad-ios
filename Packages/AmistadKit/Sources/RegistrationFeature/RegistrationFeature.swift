import AmistadAPI
import Foundation

/// Registrarse a un evento, «Mis eventos», el detalle de un registro, cancelarlo y pagarlo con tarjeta; mis
/// boletos (también sin señal), compartirlos y guardarlos en Apple Wallet; y la lista de espera.
///
/// Hacia la app: los protocolos del dominio, los view models y pantallas de la presentación, `CardCheckout` (el
/// cobro con tarjeta) y `OfflineTickets` (los boletos guardados), y los repositorios reales que arman las
/// funciones de aquí. Los de GraphQL y el archivo de boletos quedan dentro del módulo.
///
/// El detalle del evento es de `EventsFeature`: la app pone al pie la barra de registro de aquí
/// (`RegistrationBar`) con el evento ya cargado. Ninguna de las dos importa a la otra.
public enum RegistrationFeature {
    public static func liveRepository(api: GraphQLClient) -> any RegistrationRepository {
        GraphQLRegistrationRepository(api: api)
    }

    public static func liveMyRegistrationsRepository(api: GraphQLClient) -> any MyRegistrationsRepository {
        GraphQLRegistrationRepository(api: api)
    }

    public static func liveTicketsRepository(api: GraphQLClient) -> any TicketsRepository {
        GraphQLTicketsRepository(api: api)
    }

    /// El pase de Apple Wallet, bajado de `/files` con el token de la sesión.
    public static func liveWalletPassRepository(api: GraphQLClient) -> any WalletPassRepository {
        GraphQLTicketsRepository(api: api)
    }

    public static func liveWaitlistRepository(api: GraphQLClient) -> any WaitlistRepository {
        GraphQLTicketsRepository(api: api)
    }

    /// Los boletos guardados para abrir sin señal, en un archivo protegido dentro de `directory`.
    public static func ticketStore(directory: URL) -> any TicketStore {
        FileTicketStore(directory: directory)
    }
}
