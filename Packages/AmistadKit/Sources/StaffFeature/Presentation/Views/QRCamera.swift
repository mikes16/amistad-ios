import AVFoundation
import SwiftUI
import UIKit

// La cámara que lee los QR de los boletos. Es el único archivo que importa AVFoundation (`check_architecture.py` lo
// revisa) y no decide nada: entrega el texto leído, cada vez que lo lee. El antirrebote, las reglas y lo que se
// muestra viven en `ScannerViewModel`.
//
// Por qué AVFoundation y no VisionKit (`DataScannerViewController`): `AVCaptureMetadataOutput` con `.qr` lee en el
// propio sensor, rápido y en cualquier iPhone con iOS 17; deja prender la linterna (`torchMode`), que en una puerta
// con poca luz hace falta, y no depende del motor neuronal (VisionKit pide A12 o más nuevo y no expone la linterna).
// Lo que VisionKit agrega (reconocer texto, resaltar) aquí no se usa.

/// Si la app puede usar la cámara.
public enum CameraAccess: Equatable, Sendable {
    case authorized
    /// Todavía no se ha preguntado.
    case notDetermined
    /// Se negó (o está restringida): se explica y se ofrece Ajustes.
    case denied
    /// El teléfono no tiene cámara trasera (el simulador).
    case unavailable

    /// Cómo está ahora.
    public static var current: CameraAccess {
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil else { return .unavailable }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    /// Pregunta (solo la primera vez el sistema muestra el aviso, con el texto de `NSCameraUsageDescription`).
    public static func request() async -> CameraAccess {
        await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
    }
}

/// La vista de la cámara. `isActive` la prende y la apaga (con un resultado a la vista no hace falta leer); `torch`
/// prende la linterna; `onCode` recibe el texto de cada QR leído.
struct QRCamera: UIViewRepresentable {
    let isActive: Bool
    let torch: Bool
    let onCode: (String) -> Void

    func makeCoordinator() -> Reader {
        Reader(onCode: onCode)
    }

    func makeUIView(context: Context) -> CameraView {
        let view = CameraView()
        view.configure(reader: context.coordinator)
        return view
    }

    func updateUIView(_ view: CameraView, context: Context) {
        context.coordinator.onCode = onCode
        view.set(active: isActive, torch: torch)
    }

    static func dismantleUIView(_ view: CameraView, coordinator: Reader) {
        view.set(active: false, torch: false)
    }

    /// Recibe lo que lee la cámara y lo entrega en el hilo principal.
    final class Reader: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: (String) -> Void

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let text = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else {
                return
            }
            // El delegado se configura en la cola principal.
            MainActor.assumeIsolated { onCode(text) }
        }
    }

    /// La imagen de la cámara y su sesión. La sesión se prende, se apaga y cambia en su propia cola (prenderla
    /// bloquea).
    final class CameraView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        private let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "org.somosamistad.servidores.camera")
        private var device: AVCaptureDevice?
        private var wanted: (active: Bool, torch: Bool) = (false, false)

        func configure(reader: Reader) {
            guard let layer = layer as? AVCaptureVideoPreviewLayer else { return }
            layer.session = session
            layer.videoGravity = .resizeAspectFill
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else { return }
            self.device = device
            session.beginConfiguration()
            if session.canAddInput(input) { session.addInput(input) }
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(reader, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }
            session.commitConfiguration()
        }

        func set(active: Bool, torch: Bool) {
            guard wanted != (active, torch) else { return }
            wanted = (active, torch)
            let session = session
            let device = device
            queue.async {
                if active, !session.isRunning {
                    session.startRunning()
                } else if !active, session.isRunning {
                    session.stopRunning()
                }
                guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
                device.torchMode = active && torch ? .on : .off
                device.unlockForConfiguration()
            }
        }
    }
}
