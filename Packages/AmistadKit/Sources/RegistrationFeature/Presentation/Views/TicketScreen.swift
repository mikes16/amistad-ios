import AmistadCore
import AmistadDesign
import SwiftUI

/// Un boleto a pantalla completa: el QR grande (con el brillo al máximo mientras se ve), quién entra con él, la
/// función y si sirve para entrar; «Agregar a Apple Wallet» y «Compartir boleto».
public struct TicketScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: TicketViewModel

    public init(model: TicketViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: Space.s14) {
                if model.sessionChanged {
                    Banner("La sesión cambió. Este boleto ya no se muestra aquí.", tone: .warning)
                } else {
                    ticket(model.content)
                    actions
                }
            }
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle(model.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .background { FullBrightness().frame(width: 0, height: 0) }
        .task { await model.refresh() }
        .sheet(
            item: Binding(
                get: { model.shareURL.map(SharedURL.init) },
                set: { if $0 == nil { model.shareClosed() } }
            )
        ) { shared in
            ShareSheet(url: shared.url)
                .presentationDetents([.medium, .large])
        }
        .walletPassSheet(model)
        .alert(
            model.notice?.title ?? "",
            isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }),
            presenting: model.notice
        ) { _ in
            Button("Entendido", role: .cancel) { model.notice = nil }
        } message: { notice in
            Text(notice.message)
        }
    }

    private func ticket(_ content: TicketContent) -> some View {
        VStack(spacing: Space.s12) {
            VStack(spacing: Space.s4) {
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

            switch content.validity {
            case .valid:
                QRCodeImage(code: content.code)
            case .void:
                Banner("Este boleto se anuló: ya no sirve para entrar.", tone: .warning)
            case .used(let text):
                QRCodeImage(code: content.code)
                    .opacity(0.4)
                Banner(text, tone: .warning)
            case .eventCancelled:
                Banner("Este evento se canceló.", tone: .warning)
            case .sessionCancelled:
                Banner("La iglesia canceló esta función: este boleto ya no sirve para entrar.", tone: .warning)
            case .eventEnded:
                Banner("Este evento ya terminó.", tone: .info)
            case .unconfirmed:
                // Ni válido ni anulado: el código se ve, atenuado, por si en la entrada sí lo reconocen.
                QRCodeImage(code: content.code)
                    .opacity(0.4)
                Banner("No pudimos confirmar este boleto. Si tienes internet, vuelve a abrirlo.", tone: .warning)
            }
            if let progress = content.progress {
                Text(progress)
                    .textStyle(.callout)
                    .foregroundStyle(palette.inkMuted)
            }

            if let holders = content.holders {
                Text(holders)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)
            }
            if let shared = content.sharedNote {
                StatusTag(shared)
            }
            if model.isOffline {
                Label("Sin conexión: el boleto abre sin internet", systemImage: "wifi.slash")
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
            ForEach(content.entries, id: \.self) { entry in
                Label(entry, systemImage: "checkmark.circle")
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .frame(maxWidth: .infinity)
        .amistadCard(padding: Space.s20, radius: Radius.xxl)
    }

    @ViewBuilder
    private var actions: some View {
        if model.showsWallet {
            if model.isInWallet {
                Label("Ya está en tu Apple Wallet", systemImage: "checkmark.circle.fill")
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
            } else {
                WalletPassButton(isWorking: model.isAddingToWallet) {
                    Task { await model.addToWallet() }
                }
            }
        }
        if model.canShare {
            Button {
                Task { await model.share() }
            } label: {
                if model.isSharing {
                    ProgressView()
                } else {
                    Label("Compartir boleto", systemImage: "square.and.arrow.up")
                }
            }
            .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
            .disabled(model.isSharing)
        }
    }
}

#Preview("Boleto") {
    NavigationStack {
        TicketScreen(model: .preview())
    }
}

#Preview("Pase de congreso") {
    NavigationStack {
        TicketScreen(model: .preview(Ticket.samples[1]))
    }
}
