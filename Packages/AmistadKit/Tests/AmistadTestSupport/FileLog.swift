import AmistadCore
import Foundation

/// Lo que un almacén hizo con sus archivos: con qué opciones escribió cada uno y qué sacó del respaldo. Escribe de
/// verdad (en la carpeta temporal de la prueba); solo anota.
public final class FileLog: @unchecked Sendable {
    public struct Write: Equatable {
        public let name: String
        public let options: Data.WritingOptions

        public init(name: String, options: Data.WritingOptions) {
            self.name = name
            self.options = options
        }
    }

    private let lock = NSLock()
    private var writes: [Write] = []
    private var excluded: [String] = []

    public init() {}

    /// Cómo se escribió cada archivo (por nombre), en orden.
    public var written: [Write] { lock.withLock { writes } }

    /// Lo que se sacó del respaldo (por nombre), en orden.
    public var excludedFromBackup: [String] { lock.withLock { excluded } }

    /// Un `ProtectedFiles` que escribe y quita de verdad y anota.
    public func files(directory: URL, remove: ProtectedFiles.Remove? = nil) -> ProtectedFiles {
        ProtectedFiles(
            directory: directory,
            write: { [self] data, url, options in
                lock.withLock { writes.append(Write(name: url.lastPathComponent, options: options)) }
                try data.write(to: url, options: options)
            },
            remove: remove ?? { try FileManager.default.removeItem(at: $0) },
            excludeFromBackup: { [self] url in
                lock.withLock { excluded.append(url.lastPathComponent) }
                ProtectedFiles.excludeFromBackup(url)
            }
        )
    }
}
