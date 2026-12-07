import AmistadAPI
import Foundation

/// Registrarse a un evento, «Mis eventos», el detalle de un registro, cancelarlo y los boletos.
///
/// Hacia la app: `RegistrationRepository` y `MyRegistrationsRepository` (dominio), los view models y pantallas
/// de la presentación, `CardPayments` (la entrada del cobro con tarjeta, paso 3b) y los repositorios reales
/// que arman `liveRepository(api:)` y `liveMyRegistrationsRepository(api:)`. El de GraphQL queda dentro del
/// módulo.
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
}
