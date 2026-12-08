import SwiftUI
import UIKit

/// La hoja de compartir del sistema con el enlace de una invitación (y su texto). El enlace no se copia a ningún otro
/// lado: lo que la persona elija (WhatsApp, copiar…) lo decide la hoja.
struct FamilyShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
