import AmistadAPI
import Foundation

public extension GraphQLDocuments {
    /// Los nombres de todas las operaciones que trae un módulo, en orden. Solo para las pruebas: la app pide cada
    /// operación por su nombre.
    static func names(in bundle: Bundle) -> [String] {
        // Se recorre la carpeta en vez de `urls(forResourcesWithExtension:)`, que en Linux devuelve `NSURL`.
        guard let root = bundle.resourceURL else { return [] }
        let files = [root, root.appendingPathComponent("Operations")].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }
        return Set(files.filter { $0.pathExtension == "graphql" }.map { $0.deletingPathExtension().lastPathComponent })
            .sorted()
    }
}
