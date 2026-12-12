import AmistadCore
import AmistadDesign
import SwiftUI

/// La barra de registro al pie del detalle de un evento: precio y cupo con «Registrarme», o «Ya estás
/// registrado» con «Ver mi registro» y, si queda alguien de la familia sin lugar, «Registrar a alguien más». Sin
/// lugar, la lista de espera: anotarme, mi lugar en la fila, el lugar ofrecido y salir.
///
/// No presenta hojas: «Registrarme» y «Anotarme» cambian `model.sheet` y la app abre «Entrar», el registro o la
/// lista (con `gatedSheet`, que respeta «Completar perfil»).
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
            VStack(alignment: .leading, spacing: Space.s10) {
                content
                waitlist
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface)
            .overlay(alignment: .top) {
                palette.border.frame(height: 1)
            }
            .task(id: model.reloadKey) { await model.load() }
            // El reloj del lugar ofrecido: a su hora, la barra lo dice y vuelve a cargar.
            .task(id: model.offerDeadline) {
                guard let deadline = model.offerDeadline else { return }
                let wait = deadline.timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                }
                guard !Task.isCancelled else { return }
                model.offerDeadlinePassed()
            }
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
                    IconImage(.done, filled: true)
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

    @ViewBuilder
    private var waitlist: some View {
        if let state = model.waitlistState {
            switch state {
            case .canJoin:
                Button("Anotarme en la lista de espera") { model.joinWaitlist() }
                    .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
            case .waiting(let text):
                waitlistLine(text, icon: .hourglass)
            case .offered(let text):
                waitlistLine(text, icon: .star)
                Button("Registrarme ahora") { model.acceptOffer() }
                    .buttonStyle(.amistad(.primary, height: .medium, fullWidth: true))
            case .offerExpired(let text):
                waitlistLine(text, icon: .expired)
            }
            ForEach(model.otherWaitlistEntries, id: \.self) { other in
                Text(other)
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        if let notice = model.waitlistNotice {
            Text(notice)
                .textStyle(.caption)
                .foregroundStyle(palette.warningText)
        }
    }

    private func waitlistLine(_ text: String, icon: AmistadIcon) -> some View {
        HStack(spacing: Space.s10) {
            Label {
                Text(text)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
            } icon: {
                // Los tres de la lista de espera (en espera, ofrecido, vencido) van en relleno: comparten renglón.
                IconImage(icon, filled: true)
                    .foregroundStyle(palette.brandText)
            }
            Spacer(minLength: 0)
            Button("Salir de la lista") {
                Task { await model.leaveWaitlist() }
            }
            .buttonStyle(.amistad(.outline, height: .small))
            .disabled(model.isLeavingWaitlist)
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
