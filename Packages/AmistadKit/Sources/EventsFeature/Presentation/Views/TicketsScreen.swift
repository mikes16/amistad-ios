import AmistadCore
import AmistadDesign
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Los boletos de un registro, cada uno con su código QR para la entrada.
public struct TicketsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: TicketsViewModel

    public init(model: TicketsViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: Space.s14) {
                VStack(spacing: Space.s4) {
                    Text(model.eventTitle)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                        .multilineTextAlignment(.center)
                    if let date = model.date {
                        Text(date)
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                }

                if let tickets = model.state.value {
                    ForEach(tickets) { ticket in
                        VStack(spacing: Space.s12) {
                            Text(ticket.label)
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
                            if let time = ticket.time {
                                Text(time)
                                    .textStyle(.bodyStrong)
                                    .foregroundStyle(palette.ink)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .amistadCard(padding: Space.s20, radius: Radius.xxl)
                    }
                } else {
                    Banner("Este registro todavía no tiene boletos.")
                }
            }
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle(model.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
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

#Preview("Dos boletos") {
    NavigationStack {
        TicketsScreen(model: TicketsViewModel(registration: MyRegistration.samples[0]))
    }
}

#Preview("Sin boletos") {
    NavigationStack {
        TicketsScreen(model: TicketsViewModel(registration: MyRegistration.samples[1]))
    }
}
