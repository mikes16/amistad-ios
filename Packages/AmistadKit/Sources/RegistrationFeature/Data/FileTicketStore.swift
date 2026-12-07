import AmistadCore
import Foundation

/// Los boletos guardados en un archivo del teléfono, para abrirlos sin señal.
///
/// El archivo se escribe protegido hasta el primer desbloqueo (`completeFileProtectionUntilFirstUserAuthentication`)
/// y fuera de los respaldos de iCloud, y lleva la llave de la cuenta dueña. Solo guarda, lee y borra: qué se
/// guarda, a quién se entrega y cuándo se borra lo decide `OfflineTickets`. La app le da la carpeta
/// (`Application Support`); las pruebas, una temporal.
actor FileTicketStore: TicketStore {
    private let file: URL
    private let removeItem: @Sendable (URL) throws -> Void

    /// - Parameter removeItem: cómo se quita el archivo. Las pruebas lo hacen fallar, como cuando el sistema no
    ///   deja quitarlo.
    init(directory: URL, removeItem: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        file = directory.appendingPathComponent("tickets.json")
        self.removeItem = removeItem
    }

    func load() async -> SavedTickets? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let saved = (try? decoder.decode(StoredTicketsDTO.self, from: data))?.toDomain() {
            return saved
        }
        // De otra versión, sin dueño o que no se entiende: no se entrega y se quita.
        _ = remove()
        return nil
    }

    func save(_ saved: SavedTickets) async {
        do {
            try write(StoredTicketsDTO(saved))
        } catch {
            // Sin espacio o sin permiso: la próxima carga con red lo vuelve a intentar. Lo de antes no se deja: la
            // API manda.
            _ = remove()
        }
    }

    func clear() async -> Bool {
        remove()
    }

    // MARK: - Privado

    /// - Parameter atomically: escribe aparte y reemplaza (lo normal). Sin eso, escribe encima del archivo, que
    ///   se puede aunque la carpeta no deje crear ni quitar archivos.
    private func write(_ stored: StoredTicketsDTO, atomically: Bool = true) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let data = try encoder.encode(stored)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let protection: Data.WritingOptions = .completeFileProtectionUntilFirstUserAuthentication
        try data.write(to: file, options: atomically ? [.atomic, protection] : [protection])
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Quita el archivo. Si no se puede, escribe encima uno vacío y sin dueño, que nadie lee. `false` si no se
    /// pudo ninguna de las dos (`OfflineTickets` lo vuelve a intentar).
    private func remove() -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return true }
        do {
            try removeItem(file)
            return true
        } catch {
            return (try? write(.empty, atomically: false)) != nil
        }
    }
}
