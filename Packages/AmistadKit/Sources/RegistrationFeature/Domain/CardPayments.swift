import AmistadCore
import Foundation

/// Cobrar con tarjeta en la app: el lugar donde entra el paso 3b (Stripe, con Apple Pay).
///
/// Lo que se paga con tarjeta (el total, o el anticipo de un apartado) necesita apartar los lugares mientras
/// se paga, la hoja de pago con el `clientSecret` del cobro y `payRegistration` para reintentar. Nada de eso
/// existe todavía: mientras la app no tenga una implementación, el registro de un evento que se paga con
/// tarjeta explica que esta versión todavía no lo puede hacer.
@MainActor
public protocol CardPayments: AnyObject {
    /// Registra y cobra con tarjeta lo que pide `request` (`payment.needsCard`). Contesta como
    /// `createRegistration`: el registro (pagado, o apartado con su anticipo pagado) o por qué no se pudo.
    func registerAndPay(_ request: RegistrationRequest) async throws -> RegistrationOutcome
}
