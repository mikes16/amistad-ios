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
/// cerrarla desde fuera (la sesión terminó) la cierra como si la persona la deslizara.
///
/// `present` siempre regresa: con el resultado de Stripe, con `canceled` si se cerró desde fuera, o con
/// `failed` si Stripe apagó la presentación sin abrir la hoja (ver `presentationTurnedOff`).
///
/// Los dos resultados (`PaymentSheetResult` de Stripe y `CardSheetResult` del dominio) tienen casos con el mismo
/// nombre: aquí se escriben siempre con su tipo, y las funciones que reciben uno u otro tienen nombres distintos.
@MainActor
@Observable
final class StripeCardSheet: CardPaymentSheet {
    /// Una presentación de la hoja: su número y la hoja de Stripe. Lo que llegue tarde de una presentación (el
    /// resultado, o que se apagó) no toca a la siguiente.
    fileprivate struct Presentation {
        let id: Int
        let paymentSheet: PaymentSheet
    }

    /// La presentación en curso, mientras la hoja está (o va a estar) en pantalla.
    fileprivate private(set) var presentation: Presentation?
    /// Si la hoja debe estar presentada; el modificador de Stripe la abre y la cierra con esto.
    private var isPresented = false
    /// El presentador ya se armó (cerrado) y falta abrirlo cuando aparezca.
    private var waitingToPresent = false
    @ObservationIgnored private var continuation: CheckedContinuation<CardSheetResult, Never>?
    @ObservationIgnored private var presentations = 0
    private let settings: () -> StripeSettings

    init(settings: @escaping () -> StripeSettings = { .fromInfoPlist }) {
        self.settings = settings
    }

    var isAvailable: Bool {
        settings().publishableKey?.isEmpty == false
    }

    func present(clientSecret: String) async -> CardSheetResult {
        guard let configuration = configuration() else {
            return CardSheetResult.failed(message: "El pago con tarjeta todavía no está disponible.")
        }
        guard continuation == nil else {
            return CardSheetResult.failed(message: "Ya hay un pago abierto.")
        }
        presentations += 1
        let id = presentations
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            // Primero se arma el presentador (cerrado) y, cuando aparece, se abre: el de Stripe solo presenta al
            // cambiar de cerrado a abierto.
            waitingToPresent = true
            isPresented = false
            presentation = Presentation(
                id: id,
                paymentSheet: PaymentSheet(paymentIntentClientSecret: clientSecret, configuration: configuration)
            )
        }
    }

    /// Se llama al terminar la sesión. Quien cobraba ya no muestra el resultado (`CardCheckout` contesta
    /// `sessionChanged`), así que se le contesta `canceled` sin esperar a Stripe; la API sigue siendo la verdad
    /// del cobro. La hoja se cierra si está en pantalla: Stripe la cierra como si la persona la deslizara
    /// (`PaymentSheet+SwiftUI.swift`, 291); con un cobro en curso no la cierra hasta que termine
    /// (`PaymentSheetVerticalViewController.swift`, 897-902). Lo que Stripe conteste después ya no encuentra a
    /// nadie esperando.
    func dismiss() {
        if waitingToPresent {
            // Todavía no se le pidió a Stripe que la abriera: no hay nada en pantalla.
            waitingToPresent = false
            presentation = nil
        }
        isPresented = false
        resume(with: CardSheetResult.canceled)
    }

    /// Una dirección que regresa a la app después de autenticar con el banco: si es de Stripe, la atiende.
    static func handle(_ url: URL) {
        StripeAPI.handleURLCallback(with: url)
    }

    // MARK: - Para el modificador

    /// El binding de la presentación `id`: abierto solo si es la presentación en curso.
    fileprivate func isPresented(_ id: Int) -> Bool {
        presentation?.id == id && isPresented
    }

    fileprivate func presenterAppeared(_ id: Int) {
        guard presentation?.id == id, waitingToPresent else { return }
        waitingToPresent = false
        isPresented = true
    }

    /// Stripe cambió el binding de la presentación `id`. Esto depende de cómo está escrita la hoja de Stripe en la
    /// versión fija del proyecto (`exactVersion: 27.0.0` en `project.yml`); al subirla hay que volver a leer estas
    /// líneas. En `StripePaymentSheet/Source/PaymentSheet/PaymentSheet+SwiftUI.swift`, Stripe solo apaga el
    /// binding en dos lugares:
    ///
    /// 1. Al terminar la hoja (líneas 303-311): `present(from:)` recibe el resultado y, dentro de un solo
    ///    `Task { @MainActor in … }`, hace `self.parent.presented = false` (308) y en seguida
    ///    `self.parent.onCompletion(result)` (309), sin nada que espere entre los dos.
    /// 2. Si no encuentra desde dónde presentar (281-283): solo `parent.presented = false`, y nunca llama
    ///    `onCompletion`. Tampoco lo llama si se cierra una hoja que no llegó a presentarse (287-290).
    ///
    /// Y en `StripePaymentSheet/Source/PaymentSheet/PaymentSheet.swift`, todo resultado de `present(from:)` pasa
    /// por la misma terminación (124-126 y 190-206: se cierra la hoja y luego se entrega), incluidos los errores
    /// de antes de mostrarla (ya hay algo presentado, 129-134; no cargó, 183). Así, todo resultado llega por el
    /// camino 1.
    ///
    /// Por eso aquí no se decide nada en el momento: se pone en cola una revisión en el hilo principal, que solo
    /// puede correr cuando termine lo que corre ahora. En el caso 1, para entonces `onCompletion` ya entregó el
    /// resultado real (`completeWithStripeResult`), la presentación ya terminó y la revisión no hace nada: no se
    /// adelanta al resultado ni lo cambia, y un pago completado nunca se reporta como otra cosa. En el caso 2 la
    /// presentación sigue pendiente y no va a llegar nada: se termina con `failed`. La hoja no se abrió, así que
    /// no hubo cobro; aun así, como cualquier `failed`, `CardCheckout` le pregunta a la API antes de decir que no
    /// se pagó, y la persona ve por qué no se abrió en lugar de nada.
    fileprivate func presentationTurned(_ value: Bool, for id: Int) {
        guard presentation?.id == id else { return }
        isPresented = value
        guard !value else { return }
        Task { @MainActor [weak self] in
            self?.presentationTurnedOff(id)
        }
    }

    /// Stripe trajo el resultado de la presentación `id`.
    fileprivate func completeWithStripeResult(_ result: PaymentSheetResult, for id: Int) {
        // De una presentación anterior (se cerró al terminar la sesión): ya se contestó.
        guard presentation?.id == id else { return }
        endPresentation()
        resume(with: Self.cardSheetResult(result))
    }

    // MARK: - Privado

    /// La revisión que se puso en cola al apagarse el binding: si la presentación sigue pendiente, Stripe no la
    /// abrió y no va a contestar.
    private func presentationTurnedOff(_ id: Int) {
        guard presentation?.id == id, continuation != nil else { return }
        endPresentation()
        resume(with: CardSheetResult.failed(message: "No pudimos abrir el pago con tarjeta. Inténtalo de nuevo."))
    }

    private func endPresentation() {
        presentation = nil
        isPresented = false
        waitingToPresent = false
    }

    /// Contesta a quien espera en `present`, una sola vez.
    private func resume(with result: CardSheetResult) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(returning: result)
    }

    private static func cardSheetResult(_ result: PaymentSheetResult) -> CardSheetResult {
        switch result {
        case PaymentSheetResult.completed:
            return CardSheetResult.completed
        case PaymentSheetResult.canceled:
            return CardSheetResult.canceled
        case PaymentSheetResult.failed(let error):
            return CardSheetResult.failed(message: error.localizedDescription)
        }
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
            configuration.applePay = PaymentSheet.ApplePayConfiguration(merchantId: merchantID, merchantCountryCode: "MX")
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
                if let sheet, let presentation = sheet.presentation {
                    // Un ancla nueva por presentación: aparece cerrada (y entonces se abre), con su propio
                    // presentador de Stripe.
                    StripeSheetAnchor(sheet: sheet, presentation: presentation)
                        .id(presentation.id)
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
    let sheet: StripeCardSheet
    let presentation: StripeCardSheet.Presentation

    var body: some View {
        let id = presentation.id
        // Se lee aquí para que el ancla dependa de esto: cada vez que se abre o se cierra, se vuelve a dibujar y
        // el presentador de Stripe ve el cambio.
        let isPresented = sheet.isPresented(id)
        Color.clear
            .paymentSheet(
                isPresented: Binding(
                    get: { isPresented },
                    set: { sheet.presentationTurned($0, for: id) }
                ),
                paymentSheet: presentation.paymentSheet,
                onCompletion: { result in
                    sheet.completeWithStripeResult(result, for: id)
                }
            )
            .onAppear { sheet.presenterAppeared(id) }
    }
}
