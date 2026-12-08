import AmistadCore
import AmistadDesign
import SwiftUI

/// Un cobro en puerta sin confirmar en el evento (de esta pantalla o de otra, también de antes de reiniciar): qué fue,
/// a quiénes, cuánto y cuándo, con «Revisar» (la misma llave y lo mismo que se mandó). Si ya no se puede confirmar,
/// los datos para revisarlo en el panel y «Descartar», confirmado. Siempre con salida: salir no lo olvida.
struct PendingChargeView: View {
    @Environment(\.palette) private var palette
    @State private var isConfirmingDiscard = false
    let state: PendingCharges.State
    let isSending: Bool
    let review: () -> Void
    let discard: () -> Void
    /// «Salir»: deja la pantalla; el cobro sigue guardado.
    let leave: () -> Void

    init(
        state: PendingCharges.State,
        isSending: Bool,
        review: @escaping () -> Void,
        discard: @escaping () -> Void,
        leave: @escaping () -> Void
    ) {
        self.state = state
        self.isSending = isSending
        self.review = review
        self.discard = discard
        self.leave = leave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            switch state {
            case .unconfirmed(let charge):
                Banner(BoxOfficeText.pending, tone: .warning)
                details(charge)
                Button(action: review) {
                    if isSending { ProgressView() } else { Text("Revisar") }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(isSending)
            case .cannotConfirm(let charge):
                Banner(charge == nil ? BoxOfficeText.unreadable : BoxOfficeText.cannotConfirm, tone: .warning)
                if let charge { details(charge) }
                Button("Descartar", role: .destructive) { isConfirmingDiscard = true }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(isSending)
            }
            // Salir no lo olvida: sigue guardado y la taquilla vuelve a abrir en él.
            Button(leaveTitle, action: leave)
                .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                .disabled(isSending)
        }
        .confirmationDialog("¿Ya lo revisaste en el panel?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive, action: discard)
        } message: {
            Text("Al descartarlo, en este evento se vuelve a vender y cobrar. Si quedó registrado, no lo cobres otra vez.")
        }
    }

    private var leaveTitle: String {
        if case .unconfirmed = state { "Salir sin revisar" } else { "Salir" }
    }

    private func details(_ charge: PendingCharge) -> some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            ForEach(Array(BoxOfficeText.pendingDetails(charge).enumerated()), id: \.offset) { index, line in
                Text(line)
                    .textStyle(index == 0 ? .bodyStrong : .callout)
                    .foregroundStyle(index == 0 ? palette.ink : palette.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .amistadCard(padding: Space.s14)
    }
}
