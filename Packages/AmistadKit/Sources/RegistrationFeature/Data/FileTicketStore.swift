import AmistadCore
import Foundation

/// Los boletos guardados en un archivo del teléfono, para abrirlos sin señal.
///
/// El archivo se escribe como todo lo que abre sin señal (`ProtectedFiles`: de una vez, protegido hasta el primer
/// desbloqueo y fuera de los respaldos de iCloud), y lleva la llave de la cuenta dueña. Solo guarda, lee y borra: qué se
/// guarda, a quién se entrega y cuándo se borra lo decide `OfflineTickets`. La app le da la carpeta
/// (`Application Support`); las pruebas, una temporal.
///
/// Lee y escribe en su propia cola (`FileQueue`), no en el grupo cooperativo: con un disco lento, la E/S síncrona no
/// detiene lo demás.
final class FileTicketStore: TicketStore, Sendable {
    private let files: ProtectedFiles
    private let file: URL
    private let queue = FileQueue(label: "org.somosamistad.tickets")

    /// - Parameter files: cómo se escribe, se quita y se saca del respaldo (`ProtectedFiles`). Las pruebas lo hacen
    ///   fallar, como cuando el sistema no deja quitar el archivo, o anotan con qué opciones se escribió.
    init(files: ProtectedFiles) {
        self.files = files
        file = files.url("tickets.json")
    }

    convenience init(directory: URL, removeItem: @escaping ProtectedFiles.Remove = { try FileManager.default.removeItem(at: $0) }) {
        self.init(files: ProtectedFiles(directory: directory, remove: removeItem))
    }

    func load() async -> SavedTickets? {
        await queue.run { self.loadNow() }
    }

    func save(_ saved: SavedTickets) async {
        await queue.run { self.saveNow(saved) }
    }

    func clear() async -> Bool {
        await queue.run { self.remove() }
    }

    // MARK: - En la cola

    private func loadNow() -> SavedTickets? {
        guard let data = files.read(file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        if let saved = (try? decoder.decode(StoredTicketsDTO.self, from: data))?.toDomain() {
            return saved
        }
        // De otra versión, sin dueño o que no se entiende: no se entrega y se quita.
        _ = remove()
        return nil
    }

    private func saveNow(_ saved: SavedTickets) {
        do {
            try files.write(encode(StoredTicketsDTO(saved)), to: file)
        } catch {
            // Sin espacio o sin permiso: la próxima carga con red lo vuelve a intentar. Lo de antes no se deja: la
            // API manda.
            _ = remove()
        }
    }

    // MARK: - Privado

    private func encode(_ stored: StoredTicketsDTO) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(stored)
    }

    /// Quita el archivo. Si no se puede, escribe encima uno vacío y sin dueño, que nadie lee. `false` si no se
    /// pudo ninguna de las dos (`OfflineTickets` lo vuelve a intentar).
    private func remove() -> Bool {
        files.remove(file, leaving: (try? encode(.empty)) ?? Data("{}".utf8))
    }
}
