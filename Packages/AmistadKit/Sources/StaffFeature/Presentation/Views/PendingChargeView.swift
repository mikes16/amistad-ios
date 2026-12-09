import AmistadCore
import AmistadDesign
import SwiftUI

/// Un cobro en puerta sin confirmar en el evento (de esta pantalla o de otra, también de antes de reiniciar): qué fue,
/// a quiénes, cuánto y cuándo, con «Revisar» (la misma llave y lo mismo que se mandó). Si ya no se puede confirmar,
/// los datos para revisarlo en el panel y «Descartar», confirmado. Si no se pudo leer, «Volver a intentar». Salir no
/// lo olvida.
struct PendingChargeView: View {
    @Environment(\.palette) private var palette
    @State private var isConfirmingDiscard = false
    let state: PendingCharges.State
    let isSending: Bool
    /// «Revisar» tampoco tuvo respuesta.
    let message: String?
    let review: () -> Void
    let discard: () -> Void
    /// «Volver a intentar» leer lo guardado.
    let retryRead: () -> Void
    /// «Salir»: deja la pantalla; el cobro sigue guardado. `nil`: sin botón (la pantalla del evento).
    let leave: (() -> Void)?

    init(
        state: PendingCharges.State,
        isSending: Bool,
        message: String? = nil,
        review: @escaping () -> Void,
        discard: @escaping () -> Void,
        retryRead: @escaping () -> Void,
        leave: (() -> Void)? = nil
    ) {
        self.state = state
        self.isSending = isSending
        self.message = message
        self.review = review
        self.discard = discard
        self.retryRead = retryRead
        self.leave = leave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            switch state {
            case .unconfirmed(let charge):
                Banner(BoxOfficeText.pending, tone: .warning)
                if let message {
                    Banner(message, tone: .warning)
                }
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
            case .unavailable:
                Banner(BoxOfficeText.unavailable, tone: .warning)
                Button("Volver a intentar", action: retryRead)
                    .buttonStyle(.amistad(.primary, fullWidth: true))
            }
            if let leave {
                // Salir no lo olvida: sigue guardado y la taquilla vuelve a abrir en él.
                Button(leaveTitle, action: leave)
                    .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                    .disabled(isSending)
            }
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

/// Lo vendido en puerta: cuánto y cómo se cobró, y cada boleto con su QR (el código solo vive en esta pantalla).
struct SoldSaleView: View {
    @Environment(\.palette) private var palette
    let sale: BoxOfficeSale

    init(sale: BoxOfficeSale) {
        self.sale = sale
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            Banner(soldText)
            // Solo los que sirven para entrar (una venta que se canceló después trae sus boletos anulados).
            ForEach(sale.tickets.filter { $0.status == .active }) { ticket in
                VStack(spacing: Space.s8) {
                    QRCodeImage(code: ticket.code, maxWidth: 220)
                    Text(owner(of: ticket))
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var soldText: String {
        if sale.limited || RosterRegistration.isGone(sale.registration.status) {
            // Mi Taquilla ya no cubre ese registro (no llegan sus personas ni sus boletos), o se canceló después: no está
            // «listo»; solo el cobro (el aviso de la venta dice lo demás).
            guard let payment = sale.payment else { return "Venta registrada, sin costo." }
            return "Venta registrada. Se cobró \(Fmt.money(payment.amountCents)) en \(BoxOfficeText.method(payment.method).lowercased())."
        }
        let count = sale.registration.attendees.count
        let what = count == 1 ? "Registro listo" : "Registro listo: \(count) personas"
        guard let payment = sale.payment else { return "\(what), sin costo." }
        return "\(what). Se cobró \(Fmt.money(payment.amountCents)) en \(BoxOfficeText.method(payment.method).lowercased())."
    }

    private func owner(of ticket: SoldTicket) -> String {
        guard let id = ticket.attendeeId, let person = sale.registration.attendees.first(where: { $0.id == id }) else {
            return "Boleto de todo el registro"
        }
        return "Pase de \(person.name)"
    }
}
