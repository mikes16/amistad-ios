import AmistadAPI
import AmistadDesign
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Mis registros próximos, con la entrada a sus boletos.
struct MyEventsView: View {
    @Environment(\.palette) private var palette
    let registrations: [MyRegistration]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                if registrations.isEmpty {
                    ContentUnavailableView("Todavía no tienes eventos", systemImage: "ticket")
                } else {
                    ForEach(registrations) { registration in
                        NavigationLink(value: HomeRoute.tickets(registration)) {
                            HStack(spacing: Space.s12) {
                                if let date = registration.event.startsOn.date {
                                    DateTile(month: Fmt.shortMonth(date), day: String(registration.event.startsOn.day))
                                }
                                VStack(alignment: .leading, spacing: Space.s4) {
                                    Text(registration.event.title.localized)
                                        .textStyle(.bodyStrong)
                                        .foregroundStyle(palette.ink)
                                        .multilineTextAlignment(.leading)
                                    RegistrationStatusTag(registration: registration)
                                }
                                Spacer(minLength: 0)
                                RowChevron()
                            }
                            .amistadCard()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Mis eventos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RegistrationStatusTag: View {
    let registration: MyRegistration

    var body: some View {
        if registration.event.cancelled {
            StatusTag("Evento cancelado", tone: .warning)
        } else {
            switch registration.status {
            case .confirmed:
                StatusTag("Confirmado", tone: .success)
            case .pendingPayment:
                StatusTag("Pago pendiente", tone: .warning)
            case .waitlisted:
                StatusTag("Lista de espera")
            case .cancelled:
                StatusTag("Cancelado")
            case .expired:
                StatusTag("Vencido")
            case .unknown:
                EmptyView()
            }
        }
    }
}

/// Los boletos de un registro, cada uno con su código QR para la entrada.
struct TicketsView: View {
    @Environment(\.palette) private var palette
    let registration: MyRegistration

    var body: some View {
        ScrollView {
            VStack(spacing: Space.s14) {
                VStack(spacing: Space.s4) {
                    Text(registration.event.title.localized)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                        .multilineTextAlignment(.center)
                    if let date = registration.event.startsOn.date {
                        Text(Fmt.longDay(date))
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                if registration.activeTickets.isEmpty {
                    Banner("Este registro todavía no tiene boletos.")
                } else {
                    ForEach(Array(registration.activeTickets.enumerated()), id: \.element.id) { index, ticket in
                        VStack(spacing: Space.s12) {
                            Text(label(for: ticket, at: index))
                                .overlineStyle()
                                .foregroundStyle(palette.inkMuted)
                            if let image = QRCode.image(for: ticket.code) {
                                Image(uiImage: image)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 240)
                                    .padding(Space.s12)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                                    .accessibilityLabel("Código QR del boleto")
                            }
                            if let start = ticket.sessionStartsAt {
                                Text(Fmt.time(start))
                                    .textStyle(.bodyStrong)
                                    .foregroundStyle(palette.ink)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .amistadCard(padding: Space.s20, radius: Radius.xxl)
                    }
                }
            }
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle(registration.activeTickets.count == 1 ? "Boleto" : "Boletos")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func label(for ticket: TicketSummary, at index: Int) -> String {
        let name = ticket.kind == .pass ? "Pase" : "Boleto"
        let total = registration.activeTickets.count
        return total > 1 ? "\(name) \(index + 1) de \(total)" : name
    }
}

/// Dibuja el código firmado del boleto como QR.
enum QRCode {
    static func image(for code: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let rendered = CIContext().createCGImage(output, from: output.extent) else {
            return nil
        }
        return UIImage(cgImage: rendered)
    }
}
