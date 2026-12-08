import Foundation

/// Una cola propia para leer y escribir archivos. La E/S es síncrona: hecha dentro de un actor ocupa uno de los pocos
/// hilos del grupo cooperativo de Swift (tantos como núcleos) mientras el disco contesta, y todo lo demás que corre
/// con `async` espera. Aquí la espera es de un hilo de esta cola; quien la pide solo se suspende. Cada almacén tiene
/// la suya: sus operaciones van en orden y su estado solo se toca dentro de ella.
public final class FileQueue: Sendable {
    private let queue: DispatchQueue

    public init(label: String) {
        queue = DispatchQueue(label: label)
    }

    /// Hace `work` en la cola y espera su resultado sin ocupar un hilo del grupo cooperativo.
    public func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}
