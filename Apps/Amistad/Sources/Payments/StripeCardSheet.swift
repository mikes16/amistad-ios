import Observation
import RegistrationFeature
import StripePaymentSheet
import SwiftUI

/// Lo que la app necesita para cobrar con Stripe. Hoy viene del Info.plist (ajustes de compilación en
/// `project.yml`); mañana puede venir de la configuración remota sin cambiar a quien lo usa.
struct StripeSettings: Equatable {
    /// La llave publicable (`pk_…`). Sin ella no se cobra con tarjeta.
    var publishableKey: String?
    /// El Merchant ID de Apple Pay. Sin él, la hoja no ofrece Apple Pay.
    var applePayMerchantID: String?
    /// A dónde vuelve el banco después de autenticar un pago (3-D Secure): `<bundle id>://stripe-redirect`.
    var returnURL: String?

    static var fromInfoPlist: StripeSettings {
        StripeSettings(
            publishableKey: AppInfo.stripePublishableKey,
            applePayMerchantID: AppInfo.applePayMerchantID,
            returnURL: AppInfo.stripeReturnURL?.absoluteString
        )
    }
}

/// La hoja de pago de Stripe (`PaymentSheet`). Es el único archivo que importa Stripe (el script de reglas lo
/// revisa) y no decide nada: abre la hoja para un cobro, dice cómo se cerró y la cierra si se le pide. Qué
/// cobrar, cuándo y qué pasó con el cobro lo decide `RegistrationFeature` (`CardCheckout`), preguntándole a la API.
///
/// La hoja se presenta con el modificador de SwiftUI de Stripe, desde la raíz (`stripeCardSheet(_:)`): así,
/// cerrarla desde fuera (la sesión terminó) la cierra como si la persona la deslizara, y contesta `canceled`.
@MainActor
@Observable
final class StripeCardSheet: CardPaymentSheet {
    /// La hoja de este cobro, mientras dura.
    fileprivate private(set) var paymentSheet: PaymentSheet?
    /// Si está presentada; el modificador la abre y la cierra con esto.
    fileprivate var isPresented = false
    private var waitingToPresent = false
    private var continuation: CheckedContinuation<CardSheetResult, Never>?
    private let settings: () -> StripeSettings

    init(settings: @escaping () -> StripeSettings = { .fromInfoPlist }) {
        self.settings = settings
    }

    var isAvailable: Bool {
        settings().publishableKey?.isEmpty == false
    }

    func present(clientSecret: String) async -> CardSheetResult {
        guard isAvailable, let configuration = configuration() else {
            return .failed(message: "El pago con tarjeta todavía no está disponible.")
        }
        guard continuation == nil else {
            return .failed(message: "Ya hay un pago abierto.")
        }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            // Primero se arma el presentador (cerrado) y, cuando aparece, se abre: el de Stripe solo presenta
            // al cambiar de cerrado a abierto.
            waitingToPresent = true
            paymentSheet = PaymentSheet(paymentIntentClientSecret: clientSecret, configuration: configuration)
        }
    }

    func dismiss() {
        if isPresented {
            isPresented = false
        } else if waitingToPresent {
            finish(.canceled)
        }
    }

    /// Una dirección que regresa a la app después de autenticar con el banco: si es de Stripe, la atiende.
    static func handle(_ url: URL) {
        _ = StripeAPI.handleURLCallback(with: url)
    }

    // MARK: - Para el modificador

    fileprivate func presenterAppeared() {
        guard waitingToPresent else { return }
        waitingToPresent = false
        isPresented = true
    }

    fileprivate func finish(_ result: PaymentSheetResult) {
        let value: CardSheetResult
        switch result {
        case .completed:
            value = .completed
        case .canceled:
            value = .canceled
        case .failed(let error):
            value = .failed(message: error.localizedDescription)
        }
        finish(value)
    }

    private func finish(_ result: CardSheetResult) {
        waitingToPresent = false
        isPresented = false
        paymentSheet = nil
        continuation?.resume(returning: result)
        continuation = nil
    }

    private func configuration() -> PaymentSheet.Configuration? {
        let settings = settings()
        guard let key = settings.publishableKey, !key.isEmpty else { return nil }
        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: key)
        configuration.merchantDisplayName = "Amistad"
        // Nada que se pague después (OXXO y similares): el apartado dura minutos.
        configuration.allowsDelayedPaymentMethods = false
        configuration.returnURL = settings.returnURL
        if let merchantID = settings.applePayMerchantID, !merchantID.isEmpty {
            configuration.applePay = .init(merchantId: merchantID, merchantCountryCode: "MX")
        }
        return configuration
    }
}

extension View {
    /// Presenta la hoja de pago de Stripe cuando `sheet` la pide, la cierra si la sesión cambia y atiende el
    /// regreso del banco (`returnURL`). Va en la raíz de Amistad.
    func stripeCardSheet(_ sheet: StripeCardSheet?, sessionGeneration: Int) -> some View {
        modifier(StripeCardSheetPresenter(sheet: sheet, sessionGeneration: sessionGeneration))
    }
}

private struct StripeCardSheetPresenter: ViewModifier {
    let sheet: StripeCardSheet?
    let sessionGeneration: Int

    func body(content: Content) -> some View {
        content
            .background {
                if let sheet, let paymentSheet = sheet.paymentSheet {
                    StripeSheetAnchor(sheet: sheet, paymentSheet: paymentSheet)
                }
            }
            .onChange(of: sessionGeneration) {
                sheet?.dismiss()
            }
            .onOpenURL { url in
                StripeCardSheet.handle(url)
            }
    }
}

/// Un ancla invisible desde donde Stripe presenta su hoja (encima de lo que esté arriba).
private struct StripeSheetAnchor: View {
    @Bindable var sheet: StripeCardSheet
    let paymentSheet: PaymentSheet

    var body: some View {
        Color.clear
            .paymentSheet(isPresented: $sheet.isPresented, paymentSheet: paymentSheet) { result in
                sheet.finish(result)
            }
            .onAppear { sheet.presenterAppeared() }
    }
}
