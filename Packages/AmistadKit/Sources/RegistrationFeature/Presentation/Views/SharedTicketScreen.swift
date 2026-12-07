import AmistadCore
import AmistadDesign
import SwiftUI

/// Un boleto que alguien compartió, abierto desde su enlace: se ve sin cuenta y se guarda en mis boletos.
///
/// No presenta hojas: «Guardar en mis boletos» sin sesión cambia `model.sheet` y la app abre «Iniciar sesión»
/// (con `gatedSheet`, que respeta «Completar perfil») y avisa al cerrarla (`signInClosed()`).
public struct SharedTicketScreen: View {
    @Environment(\.palette) private var palette
    private let model: SharedTicketViewModel
    private let openTickets: () -> Void

    /// - Parameter openTickets: «Ver mis boletos», ya guardado.
    public init(model: SharedTicketViewModel, openTickets: @escaping () -> Void) {
        self.model = model
        self.openTickets = openTickets
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: Space.s14) {
                if let content = model.state.value {
                    ticket(content)
                    if let notice = model.notice {
                        Banner(notice, tone: .warning)
                    }
                    if let standing = model.standingText {
                        Label(standing, systemImage: model.isSaved ? "checkmark.circle.fill" : "info.circle")
                            .textStyle(.bodyStrong)
                            .foregroundStyle(palette.ink)
                        if model.isSaved || model.standing == .mine {
                            Button("Ver mis boletos", action: openTickets)
                                .buttonStyle(.amistad(.primary, fullWidth: true))
                        } else if model.canSignIn {
                            Button("Iniciar sesión") { model.signIn() }
                                .buttonStyle(.amistad(.primary, fullWidth: true))
                        }
                    } else if content.isActive {
                        Button {
                            Task { await model.save() }
                        } label: {
                            if model.isSaving {
                                ProgressView()
                            } else {
                                Text("Guardar en mis boletos")
                            }
                        }
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                        .disabled(!model.canSave)
                    }
                } else if let error = model.errorText {
                    Banner(error, tone: .warning)
                    Button("Reintentar") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.amistad(.outline, height: .medium))
                } else {
                    ProgressView()
                        .padding(Space.s20)
                }
            }
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle("Boleto compartido")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    private func ticket(_ content: SharedTicketContent) -> some View {
        VStack(spacing: Space.s12) {
            VStack(spacing: Space.s4) {
                Text(content.kind)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(content.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)
                if let date = content.date {
                    Text(date)
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                }
                if let time = content.time {
                    Text(time)
                        .textStyle(.bodyStrong)
                        .foregroundStyle(palette.ink)
                }
            }
            if let status = content.status {
                Banner(status, tone: .warning)
            } else {
                QRCodeImage(code: content.code)
            }
            if let holders = content.holders {
                Text(holders)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)
            }
            Text(content.expires)
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
        }
        .frame(maxWidth: .infinity)
        .amistadCard(padding: Space.s20, radius: Radius.xxl)
    }
}

#Preview("Boleto compartido") {
    NavigationStack {
        SharedTicketScreen(model: .preview(), openTickets: {})
    }
}
