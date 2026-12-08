import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// El código firmado de un boleto, dibujado como QR, sobre blanco (en tema claro y oscuro) para que lo lea la
/// cámara en la entrada. Lo usan los boletos (Amistad) y la venta en taquilla (Servidores).
public struct QRCodeImage: View {
    let code: String
    var maxWidth: CGFloat

    public init(code: String, maxWidth: CGFloat = 280) {
        self.code = code
        self.maxWidth = maxWidth
    }

    public var body: some View {
        if let image = QRCode.image(for: code) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: maxWidth)
                .padding(Space.s16)
                .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .accessibilityLabel("Código QR del boleto")
        }
    }
}

/// Dibuja un código como QR.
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
