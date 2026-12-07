import AmistadCore
import Foundation

/// Los boletos guardados en un archivo del teléfono, para abrirlos sin señal.
///
/// El archivo se escribe protegido hasta el primer desbloqueo (`completeFileProtectionUntilFirstUserAuthentication`)
/// y fuera de los respaldos de iCloud. Solo guarda y lee: qué se guarda y cuándo se borra lo decide
/// `OfflineTickets`. La app le da la carpeta (`Application Support`); las pruebas, una temporal.
actor FileTicketStore: TicketStore {
    private let file: URL

    init(directory: URL) {
        file = directory.appendingPathComponent("tickets.json")
    }

    func load() async -> SavedTickets? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return (try? decoder.decode(StoredTicketsDTO.self, from: data))?.toDomain()
    }

    func save(_ saved: SavedTickets) async {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(StoredTicketsDTO(saved)) else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            // Sin espacio o sin permiso: la próxima carga con red lo vuelve a intentar. Lo de antes no se deja a
            // medias: si quedó, se borra.
            try? FileManager.default.removeItem(at: file)
        }
    }

    func clear() async {
        try? FileManager.default.removeItem(at: file)
    }
}
