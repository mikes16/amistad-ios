import AmistadCore
import AmistadDesign
import SwiftUI

public extension View {
    /// Mantenimiento y versión, en la raíz de la app (`ServiceGateViewModel`): con mantenimiento o versión obligatoria,
    /// una pantalla que tapa todo con el mensaje del servidor y «Reintentar» o el botón a la tienda; con versión
    /// recomendada, un aviso arriba que se puede cerrar. Pregunta el estado al abrir y al volver al frente.
    ///
    /// - Parameters:
    ///   - keepsWorking: hay trabajo que no se debe tapar (en Servidores, todo lo que funciona sin red): entonces se
    ///     avisa arriba. Lo decide el paquete (`StaffEntryViewModel.worksWithoutServer`); la vista solo lo pinta.
    func serviceGate(_ model: ServiceGateViewModel, keepsWorking: Bool = false) -> some View {
        modifier(ServiceGate(model: model, keepsWorking: keepsWorking, savedTickets: Optional<() -> EmptyView>.none))
    }

    /// Igual, y con la app tapada y boletos guardados de la cuenta con sesión, la pantalla ofrece «Ver mis boletos
    /// guardados» (Amistad): `savedTickets` se presenta encima de la compuerta, que no se quita (lo demás sigue tapado).
    func serviceGate<Tickets: View>(
        _ model: ServiceGateViewModel,
        keepsWorking: Bool = false,
        @ViewBuilder savedTickets: @escaping () -> Tickets
    ) -> some View {
        modifier(ServiceGate(model: model, keepsWorking: keepsWorking, savedTickets: savedTickets))
    }
}

private struct ServiceGate<Tickets: View>: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let model: ServiceGateViewModel
    let keepsWorking: Bool
    let savedTickets: (() -> Tickets)?

    func body(content: Content) -> some View {
        let presentation = model.presentation(keepsWorking: keepsWorking)
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                notice(presentation)
            }
            // Encima de todo lo de la raíz. Lo que esté abierto encima (una hoja) sigue, y sus llamadas reciben el mismo
            // aviso del servidor.
            .overlay {
                if case .cover(let block) = presentation {
                    ServiceGateScreen(
                        block: block,
                        isChecking: model.isChecking,
                        storeHint: model.storeHint,
                        retry: { Task { await model.refresh() } },
                        openStore: { openURL($0) },
                        savedTickets: savedTicketsAction()
                    )
                    .sheet(isPresented: showingSavedTickets) {
                        savedTickets?()
                    }
                }
            }
            // Tapada, si hay boletos guardados se ofrecen. Con mantenimiento (tapando o arriba) se vuelve a preguntar sola
            // cada minuto.
            .task(id: presentation) {
                if case .cover = presentation { await model.checkSavedTickets() }
                await model.keepChecking()
            }
            .task { await model.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.refresh() } }
            }
    }

    /// «Ver mis boletos guardados», si la app lo ofrece y hay boletos guardados.
    private func savedTicketsAction() -> (() -> Void)? {
        guard savedTickets != nil, model.offersSavedTickets else { return nil }
        return { model.showSavedTickets() }
    }

    /// Los boletos guardados, encima de la compuerta: al cerrarlos, la compuerta sigue ahí.
    private var showingSavedTickets: Binding<Bool> {
        Binding(
            get: { model.isShowingSavedTickets },
            set: { if !$0 { model.closeSavedTickets() } }
        )
    }

    @ViewBuilder
    private func notice(_ presentation: ServiceGateViewModel.Presentation) -> some View {
        if case .banner(let block) = presentation {
            HStack(alignment: .top, spacing: Space.s8) {
                Banner(model.bannerText(block), tone: .warning)
                if case .updateRequired(_, let url?) = block {
                    Button("Tienda") { openURL(url) }
                        .buttonStyle(AmistadButtonStyle(.outline, height: .small))
                }
            }
            .padding(.horizontal, Space.s14)
            .padding(.bottom, Space.s6)
        } else if presentation == .none, let recommendation = model.recommendation {
            VStack(alignment: .leading, spacing: Space.s8) {
                Banner(recommendation.message, tone: .info)
                HStack(spacing: Space.s8) {
                    if let url = recommendation.storeURL {
                        Button("Actualizar") { openURL(url) }
                            .buttonStyle(AmistadButtonStyle(.tint, height: .small))
                    }
                    Button("Ahora no") { model.dismissRecommendation() }
                        .buttonStyle(AmistadButtonStyle(.outline, height: .small))
                }
            }
            .padding(.horizontal, Space.s14)
            .padding(.bottom, Space.s6)
        }
    }
}

/// La pantalla que tapa la app: mantenimiento («Reintentar») o versión obligatoria (la tienda y «Ya actualicé»), y «Ver
/// mis boletos guardados» si hay.
struct ServiceGateScreen: View {
    @Environment(\.palette) private var palette
    let block: ServiceGateViewModel.Block
    let isChecking: Bool
    let storeHint: String
    let retry: () -> Void
    let openStore: (URL) -> Void
    let savedTickets: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(spacing: Space.s20) {
                Image(systemName: symbol)
                    .font(.system(.largeTitle))
                    .foregroundStyle(palette.brandText)
                    .accessibilityHidden(true)
                Text(title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)
                    .multilineTextAlignment(.center)
                action
                if let savedTickets {
                    Button("Ver mis boletos guardados", action: savedTickets)
                        .buttonStyle(AmistadButtonStyle(.outline, fullWidth: true))
                }
            }
            .padding(Space.s28)
            .frame(maxWidth: .infinity)
            .padding(.top, 96)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.bg.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder
    private var action: some View {
        switch block {
        case .maintenance:
            retryButton("Reintentar", kind: .primary)
        case .updateRequired(_, let url):
            if let url {
                Button("Ir a la tienda") { openStore(url) }
                    .buttonStyle(AmistadButtonStyle(.primary, fullWidth: true))
            } else {
                Text(storeHint)
                    .textStyle(.callout)
                    .foregroundStyle(palette.inkMuted)
                    .multilineTextAlignment(.center)
            }
            // Ya actualizada desde la tienda, vuelve a preguntar.
            retryButton("Ya actualicé", kind: .outline)
        }
    }

    private func retryButton(_ title: String, kind: AmistadButtonStyle.Kind) -> some View {
        Button(action: retry) {
            if isChecking {
                ProgressView()
            } else {
                Text(title)
            }
        }
        .buttonStyle(AmistadButtonStyle(kind, fullWidth: true))
        .disabled(isChecking)
    }

    private var title: String {
        switch block {
        case .maintenance: AppError(.maintenance).title
        case .updateRequired: AppError(.updateRequired).title
        }
    }

    private var message: String {
        switch block {
        case .maintenance(let message), .updateRequired(let message, _): message
        }
    }

    private var symbol: String {
        switch block {
        case .maintenance: AppError(.maintenance).symbol
        case .updateRequired: AppError(.updateRequired).symbol
        }
    }
}
