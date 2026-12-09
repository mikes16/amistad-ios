import Foundation

/// Cómo se escriben en el teléfono los archivos que deben abrir sin señal (los boletos, la lista de asistentes, mis
/// permisos de Servidores): de una vez, protegidos hasta el primer desbloqueo y fuera de los respaldos de iCloud.
///
/// Las opciones son datos (`writing`, `overwriting`) y escribir, quitar y sacar de los respaldos se inyectan: así una
/// prueba puede revisar con qué se escribió cada archivo, que una escritura cortada deja la anterior y que un borrado
/// que falla deja un archivo que nadie lee.
public struct ProtectedFiles: Sendable {
    public typealias Write = @Sendable (Data, URL, Data.WritingOptions) throws -> Void
    public typealias Remove = @Sendable (URL) throws -> Void
    public typealias Exclude = @Sendable (URL) -> Void

    /// Aparte y luego reemplaza (`.atomic`: una escritura que se corta deja la anterior), protegido hasta el primer
    /// desbloqueo.
    public static let writing: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    /// Encima del archivo, sin `.atomic`: se puede aunque la carpeta no deje crear ni quitar archivos. Para dejar uno
    /// que nadie lee cuando no se puede quitar.
    public static let overwriting: Data.WritingOptions = [.completeFileProtectionUntilFirstUserAuthentication]

    public let directory: URL
    private let writeData: Write
    private let removeItem: Remove
    private let exclude: Exclude

    /// - Parameters:
    ///   - write: cómo se escribe un archivo. Las pruebas lo hacen fallar (sin espacio) o anotan las opciones.
    ///   - remove: cómo se quita. Las pruebas lo hacen fallar, como cuando el sistema no deja.
    ///   - excludeFromBackup: cómo se saca del respaldo. Las pruebas anotan a qué se le aplicó.
    public init(
        directory: URL,
        write: @escaping Write = { data, url, options in try data.write(to: url, options: options) },
        remove: @escaping Remove = { try FileManager.default.removeItem(at: $0) },
        excludeFromBackup: @escaping Exclude = ProtectedFiles.excludeFromBackup
    ) {
        self.directory = directory
        writeData = write
        removeItem = remove
        exclude = excludeFromBackup
    }

    /// La carpeta de un almacén dentro de `Application Support` de la app (`Tickets`, `Rosters`…). Sin esa carpeta (no
    /// pasa en un teléfono), la temporal.
    public static func supportDirectory(_ name: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent(name, isDirectory: true)
    }

    public func url(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    public func read(_ file: URL) -> Data? {
        try? Data(contentsOf: file)
    }

    public func exists(_ file: URL) -> Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    /// Escribe de una vez (`writing`) y saca del respaldo la carpeta y el archivo.
    public func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        exclude(directory)
        try writeData(data, file, Self.writing)
        exclude(file)
    }

    /// Quita el archivo. Si no se puede, escribe encima `empty` (algo que nadie lee). `false` si no se pudo ninguna
    /// de las dos.
    public func remove(_ file: URL, leaving empty: Data) -> Bool {
        guard exists(file) else { return true }
        do {
            try removeItem(file)
            return true
        } catch {
            return (try? writeData(empty, file, Self.overwriting)) != nil
        }
    }

    /// Fuera de los respaldos de iCloud: lo guardado no sobrevive a la sesión, tampoco en otro teléfono.
    public static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
