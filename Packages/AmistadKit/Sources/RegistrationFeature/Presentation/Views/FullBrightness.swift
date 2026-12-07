import SwiftUI
import UIKit

/// Sube el brillo de la pantalla al máximo mientras un boleto está a la vista, para que el QR se lea en la
/// entrada, y lo regresa como estaba al salir de la pantalla y también cuando la app deja de estar al frente
/// (otra app, el centro de control, el teléfono bloqueado). Al volver al frente con el boleto a la vista, lo sube
/// otra vez.
struct FullBrightness: UIViewRepresentable {
    func makeUIView(context: Context) -> BrightnessView {
        BrightnessView()
    }

    func updateUIView(_ uiView: BrightnessView, context: Context) {}

    final class BrightnessView: UIView {
        /// El brillo de antes, mientras está subido.
        private var previous: CGFloat?
        private weak var screen: UIScreen?
        private var observers: [NSObjectProtocol] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                observeTheApp()
                raise()
            } else {
                stopObserving()
                restore()
            }
        }

        private func raise() {
            guard previous == nil, let screen = window?.windowScene?.screen else { return }
            previous = screen.brightness
            self.screen = screen
            screen.brightness = 1
        }

        private func restore() {
            if let previous, let screen {
                screen.brightness = previous
            }
            previous = nil
            screen = nil
        }

        private func observeTheApp() {
            guard observers.isEmpty else { return }
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.restore() }
                },
                center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.raise() }
                },
            ]
        }

        private func stopObserving() {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
            observers = []
        }
    }
}
