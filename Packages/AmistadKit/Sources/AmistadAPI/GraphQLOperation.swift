import CryptoKit
import Foundation

/// Una operación registrada: su texto vive en `Operations/<name>.graphql`.
///
/// La API en producción solo ejecuta operaciones registradas (`TRUSTED_DOCUMENTS=enforce`), así que
/// el texto que se manda es exactamente el del archivo y `scripts/trusted_documents.py` genera con los
/// mismos archivos el manifiesto que se commitea en el repositorio de la API.
public struct GraphQLOperation<Response: Decodable>: Sendable {
    /// Nombre del archivo y de la operación dentro del documento.
    public let name: String

    public init(_ name: String) {
        self.name = name
    }

    /// El texto exacto que se manda en `query`.
    public func document() throws -> String {
        try GraphQLDocuments.text(named: name)
    }
}

public enum GraphQLDocuments {
    /// Texto del documento, sin espacios al inicio ni al final.
    public static func text(named name: String) throws -> String {
        let bundle = Bundle.module
        let url = bundle.url(forResource: name, withExtension: "graphql")
            ?? bundle.url(forResource: name, withExtension: "graphql", subdirectory: "Operations")
        guard let url, let raw = try? String(contentsOf: url, encoding: .utf8) else {
            throw APIError.missingDocument(name)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Huella del documento: el sha256 de su texto, en hexadecimal. Es el `id` del manifiesto.
    public static func id(of text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Todas las operaciones que trae el paquete.
    public static let names: [String] = [
        "Home",
        "HomeMine",
        "Announcements",
        "Announcement",
        "MarkAnnouncementsRead",
        "MarkAnnouncementOpened",
        "NotificationPreferences",
        "UpdateNotificationPreferences",
        "RegisterDevice",
        "UnregisterDevice",
        "Events",
        "Messages",
        "Groups",
        "Me",
    ]
}
