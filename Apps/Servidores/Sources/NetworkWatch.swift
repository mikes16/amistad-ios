import Network
import Observation
import Foundation

/// Si el teléfono tiene red. Cuando vuelve, la raíz vuelve a pedir mis permisos (a lo mejor se entró con los
/// guardados). Es el único archivo que importa `Network`.
@MainActor
@Observable
final class NetworkWatch {
    private(set) var isOnline = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self, self.isOnline != online else { return }
                self.isOnline = online
            }
        }
        monitor.start(queue: DispatchQueue(label: "org.somosamistad.servidores.network"))
    }
}
