import AmistadCore
import AmistadDesign
import SwiftUI

public extension View {
    /// Mantenimiento y versión, en la raíz de la app (`ServiceGateViewModel`): con mantenimiento o versión obligatoria,
    /// una pantalla que tapa todo con el mensaje del servidor y «Reintentar» o el botón a la tienda; con versión
    /// recomendada, un aviso arriba que se puede cerrar. Pregunta el estado al abrir y al volver al frente.
    ///
    /// - Parameter keepsWorking: hay trabajo a la vista que no se debe tapar (en Servidores, el escáner con el turno
    ///   abierto y la cola de entradas): entonces se avisa arriba.
    func serviceGate(_ model: ServiceGateViewModel, keepsWorking: Bool = false) -> some View {
        modifier(ServiceGate(model: model, keepsWorking: keepsWorking))
    }
}

private struct ServiceGate: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let model: ServiceGateViewModel
    let keepsWorking: Bool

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
                        retry: { Task { await model.refresh() } },
                        openStore: { openURL($0) }
                    )
                }
            }
            .task { await model.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.refresh() } }
            }
    }

    @ViewBuilder
    private func notice(_ presentation: ServiceGateViewModel.Presentation) -> some View {
        if case .banner(let block) = presentation {
            HStack(alignment: .top, spacing: Space.s8) {
                Banner(Self.bannerText(block), tone: .warning)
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

    private static func bannerText(_ block: ServiceGateViewModel.Block) -> String {
        switch block {
        case .maintenance(let message):
            "\(message) Lo que marques se guarda en el teléfono y se sube cuando vuelva el servicio."
        case .updateRequired(let message, _):
            "\(message) Lo que marques se guarda en el teléfono y se sube al actualizar."
        }
    }
}

/// La pantalla que tapa la app: mantenimiento («Reintentar») o versión obligatoria (la tienda).
struct ServiceGateScreen: View {
    @Environment(\.palette) private var palette
    let block: ServiceGateViewModel.Block
    let isChecking: Bool
    let retry: () -> Void
    let openStore: (URL) -> Void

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
            Button(action: retry) {
                if isChecking {
                    ProgressView()
                } else {
                    Text("Reintentar")
                }
            }
            .buttonStyle(AmistadButtonStyle(.primary, fullWidth: true))
            .disabled(isChecking)
        case .updateRequired(_, let url):
            if let url {
                Button("Ir a la tienda") { openStore(url) }
                    .buttonStyle(AmistadButtonStyle(.primary, fullWidth: true))
            } else {
                Text("Búscala en la App Store.")
                    .textStyle(.callout)
                    .foregroundStyle(palette.inkMuted)
            }
        }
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
