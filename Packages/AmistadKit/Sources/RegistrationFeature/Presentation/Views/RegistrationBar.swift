import AmistadCore
import AmistadDesign
import SwiftUI

/// La barra de registro al pie del detalle de un evento: precio y cupo con «Registrarme», o «Ya estás
/// registrado» con «Ver mi registro» y, si queda alguien de la familia sin lugar, «Registrar a alguien más».
///
/// No presenta hojas: «Registrarme» cambia `model.sheet` y la app abre «Entrar» o el registro (con
/// `gatedSheet`, que respeta «Completar perfil»).
public struct RegistrationBar: View {
    @Environment(\.palette) private var palette
    private let model: RegistrationBarViewModel
    private let openRegistration: (MyRegistration) -> Void

    /// - Parameter openRegistration: «Ver mi registro».
    public init(model: RegistrationBarViewModel, openRegistration: @escaping (MyRegistration) -> Void) {
        self.model = model
        self.openRegistration = openRegistration
    }

    public var body: some View {
        if model.isVisible {
            content
                .padding(.horizontal, Space.s20)
                .padding(.vertical, Space.s12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface)
                .overlay(alignment: .top) {
                    palette.border.frame(height: 1)
                }
                .task(id: model.reloadKey) { await model.load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.status {
        case .registered(let registration, let text):
            VStack(alignment: .leading, spacing: Space.s10) {
                Label {
                    Text(text)
                        .textStyle(.bodyStrong)
                        .foregroundStyle(palette.ink)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(palette.success)
                }
                HStack(spacing: Space.s10) {
                    Button("Ver mi registro") { openRegistration(registration) }
                        .buttonStyle(.amistad(.primary, height: .medium, fullWidth: true))
                    if model.canRegisterSomeoneElse {
                        Button("Registrar a alguien más") { model.register() }
                            .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                    }
                }
            }
        case .open:
            HStack(spacing: Space.s12) {
                priceColumn(detail: model.places)
                Spacer(minLength: 0)
                Button("Registrarme") { model.register() }
                    .buttonStyle(.amistad(.primary, height: .medium))
            }
        case .opensLater(let text):
            priceColumn(detail: text)
        case .closed:
            priceColumn(detail: "El registro está cerrado")
        case .full:
            priceColumn(detail: "Ya no hay lugares")
        case .notInApp(let text):
            priceColumn(detail: text)
        }
    }

    private func priceColumn(detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let price = model.price {
                Text(price)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
            }
            if let note = model.priceNote {
                Text(note)
                    .textStyle(.caption)
                    .foregroundStyle(palette.brandText)
            }
            if let detail {
                Text(detail)
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
        }
    }
}

#Preview("Abierto") {
    Color.clear
        .safeAreaInset(edge: .bottom) {
            RegistrationBar(model: .preview(), openRegistration: { _ in })
        }
}

#Preview("Ya registrado") {
    Color.clear
        .safeAreaInset(edge: .bottom) {
            RegistrationBar(model: .preview(registered: true), openRegistration: { _ in })
        }
}

#Preview("Funciones gratis") {
    Color.clear
        .safeAreaInset(edge: .bottom) {
            RegistrationBar(model: .preview(.play), openRegistration: { _ in })
        }
}
