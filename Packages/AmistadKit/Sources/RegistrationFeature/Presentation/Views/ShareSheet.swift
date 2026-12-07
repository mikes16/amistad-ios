import SwiftUI
import UIKit

/// La hoja de compartir del sistema, con una dirección.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Una dirección para compartir, mientras está abierta la hoja.
struct SharedURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Sube el brillo de la pantalla al máximo mientras esta vista está en una ventana, para que el QR se lea en
/// la entrada, y lo regresa como estaba al salir.
struct FullBrightness: UIViewRepresentable {
    func makeUIView(context: Context) -> BrightnessView {
        BrightnessView()
    }

    func updateUIView(_ uiView: BrightnessView, context: Context) {}

    final class BrightnessView: UIView {
        private var previous: CGFloat?
        private weak var screen: UIScreen?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let screen = window?.windowScene?.screen {
                guard previous == nil else { return }
                previous = screen.brightness
                self.screen = screen
                screen.brightness = 1
            } else {
                restore()
            }
        }

        private func restore() {
            if let previous, let screen {
                screen.brightness = previous
            }
            previous = nil
            screen = nil
        }
    }
}
