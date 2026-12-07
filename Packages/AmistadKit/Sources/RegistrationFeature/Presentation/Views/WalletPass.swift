import PassKit
import SwiftUI
import UIKit

// Apple Wallet. Es el único archivo que importa PassKit (el script de reglas lo revisa): el botón oficial
// «Agregar a Apple Wallet» y la hoja del sistema que agrega el pase que la API firmó.

/// El botón oficial de Apple Wallet. Solo se pinta si el teléfono puede agregar pases.
struct WalletPassButton: View {
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        if PKAddPassesViewController.canAddPasses() {
            AddPassButton(action: action)
                .frame(height: 50)
                .disabled(isWorking)
                .opacity(isWorking ? 0.5 : 1)
                .accessibilityLabel("Agregar a Apple Wallet")
        }
    }
}

private struct AddPassButton: UIViewRepresentable {
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeUIView(context: Context) -> PKAddPassButton {
        let button = PKAddPassButton(addPassButtonStyle: .black)
        button.addTarget(context.coordinator, action: #selector(Coordinator.tapped), for: .touchUpInside)
        return button
    }

    func updateUIView(_ uiView: PKAddPassButton, context: Context) {
        context.coordinator.action = action
    }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void

        init(action: @escaping () -> Void) {
            self.action = action
        }

        @objc func tapped() {
            action()
        }
    }
}

extension View {
    /// Presenta la hoja de Apple Wallet con el pase que bajó `model`. Si el pase no se puede abrir, lo avisa.
    func walletPassSheet(_ model: TicketViewModel) -> some View {
        modifier(WalletPassSheet(model: model))
    }
}

private struct WalletPassSheet: ViewModifier {
    let model: TicketViewModel

    func body(content: Content) -> some View {
        content
            .sheet(
                item: Binding(
                    get: { model.walletPass.flatMap(OpenPass.init) },
                    set: { if $0 == nil { model.walletClosed() } }
                )
            ) { pass in
                AddPassesSheet(pass: pass.pass) { added in
                    model.walletClosed(added: added)
                }
                .ignoresSafeArea()
            }
            .onChange(of: model.walletPass?.id) {
                if let pass = model.walletPass, OpenPass(pass) == nil {
                    model.walletFailed()
                }
            }
    }
}

/// Un pase que el teléfono sí pudo abrir.
private struct OpenPass: Identifiable {
    let id: UUID
    let pass: PKPass

    init?(_ pass: TicketViewModel.WalletPass) {
        guard let opened = try? PKPass(data: pass.data) else { return nil }
        id = pass.id
        self.pass = opened
    }
}

/// La hoja del sistema que agrega el pase. Con delegado: según la documentación de
/// `addPassesViewControllerDidFinish(_:)`, quien lo implementa cierra la hoja; aquí la cierra la app (con el
/// estado de la pantalla), y de paso sabe si el pase quedó en la billetera.
private struct AddPassesSheet: UIViewControllerRepresentable {
    let pass: PKPass
    let finished: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(pass: pass, finished: finished)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        guard let controller = PKAddPassesViewController(pass: pass) else { return UIViewController() }
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, PKAddPassesViewControllerDelegate {
        let pass: PKPass
        let finished: (Bool) -> Void

        init(pass: PKPass, finished: @escaping (Bool) -> Void) {
            self.pass = pass
            self.finished = finished
        }

        nonisolated func addPassesViewControllerDidFinish(_ controller: PKAddPassesViewController) {
            MainActor.assumeIsolated {
                finished(PKPassLibrary().containsPass(pass))
            }
        }
    }
}
