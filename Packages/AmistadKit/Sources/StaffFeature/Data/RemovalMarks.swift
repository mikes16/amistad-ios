import AmistadCore
import Foundation

/// Los archivos que no se pudieron quitar ni vaciar (ni con `ProtectedFiles.remove`): no se vuelven a entregar, y se
/// reintentan después, también al reiniciar la app. Se anotan en `pending-removals.json`, en la misma carpeta; si ni
/// eso se puede escribir, quedan anotados mientras la app está abierta.
struct RemovalMarks {
    private let files: ProtectedFiles
    private let file: URL
    private(set) var names: Set<String>

    init(files: ProtectedFiles) {
        self.files = files
        file = files.url("pending-removals.json")
        names = files.read(file).flatMap { try? JSONDecoder().decode([String].self, from: $0) }.map(Set.init) ?? []
    }

    func contains(_ name: String) -> Bool {
        names.contains(name)
    }

    mutating func mark(_ name: String) {
        guard names.insert(name).inserted else { return }
        persist()
    }

    mutating func unmark(_ name: String) {
        guard names.remove(name) != nil else { return }
        persist()
    }

    private func persist() {
        if names.isEmpty {
            _ = files.remove(file, leaving: Data("[]".utf8))
        } else if let data = try? JSONEncoder().encode(names.sorted()) {
            try? files.write(data, to: file)
        }
    }
}
