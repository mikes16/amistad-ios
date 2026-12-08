import Foundation

/// Texto en dos idiomas. El español siempre viene; el inglés es opcional.
public struct LocalizedText: Hashable, Sendable {
    public let es: String
    public let en: String?

    public init(es: String, en: String? = nil) {
        self.es = es
        self.en = en
    }

    /// El texto que se muestra: en español, como toda la interfaz (no según el idioma del teléfono: un iPhone en
    /// inglés veía títulos en inglés dentro de pantallas en español). El inglés solo si falta el español.
    public var localized: String {
        if es.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let en, !en.isEmpty {
            return en
        }
        return es
    }
}
