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
