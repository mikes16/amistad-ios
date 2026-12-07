#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// Una operación registrada: su texto vive en `Data/Operations/<name>.graphql` de la funcionalidad que la usa.
///
/// La API en producción solo ejecuta operaciones registradas (`TRUSTED_DOCUMENTS=enforce`), así que
/// el texto que se manda es exactamente el del archivo y `scripts/trusted_documents.py` genera con los
/// mismos archivos el manifiesto que se commitea en el repositorio de la API.
public struct GraphQLOperation<Response: Decodable>: Sendable {
    /// Nombre del archivo y de la operación dentro del documento.
    public let name: String
    /// El módulo que trae el archivo: cada funcionalidad pasa su `Bundle.module`.
    public let bundle: Bundle

    public init(_ name: String, bundle: Bundle) {
        self.name = name
        self.bundle = bundle
    }

    /// El texto exacto que se manda en `query`.
    public func document() throws -> String {
        try GraphQLDocuments.text(named: name, in: bundle)
    }
}

public enum GraphQLDocuments {
    /// Texto del documento, sin espacios al inicio ni al final.
    public static func text(named name: String, in bundle: Bundle) throws -> String {
        let url = bundle.url(forResource: name, withExtension: "graphql")
            ?? bundle.url(forResource: name, withExtension: "graphql", subdirectory: "Operations")
        guard let url, let raw = try? String(contentsOf: url, encoding: .utf8) else {
            throw APIError.missingDocument(name)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Los nombres de todas las operaciones que trae un módulo, en orden.
    public static func names(in bundle: Bundle) -> [String] {
        // Se recorre la carpeta en vez de `urls(forResourcesWithExtension:)`, que en Linux devuelve `NSURL`.
        guard let root = bundle.resourceURL else { return [] }
        let files = [root, root.appendingPathComponent("Operations")].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }
        return Set(files.filter { $0.pathExtension == "graphql" }.map { $0.deletingPathExtension().lastPathComponent })
            .sorted()
    }

    /// Huella del documento: el sha256 de su texto, en hexadecimal. Es el `id` del manifiesto.
    public static func id(of text: String) -> String {
        Hashing.sha256Hex(text)
    }
}

/// SHA-256 sin importar CryptoKit fuera de este archivo: la huella de las operaciones registradas, la del
/// nonce de «Iniciar sesión con Apple» y la llave de la cuenta. Usa CryptoKit en Apple y swift-crypto en Linux.
public enum Hashing {
    /// El sha256 del texto en UTF-8, en hexadecimal con minúsculas.
    public static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
