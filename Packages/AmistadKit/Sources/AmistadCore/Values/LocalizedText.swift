import Foundation

/// Texto en dos idiomas. El español siempre viene; el inglés es opcional.
public struct LocalizedText: Hashable, Sendable {
    public let es: String
    public let en: String?

    public init(es: String, en: String? = nil) {
        self.es = es
        self.en = en
    }

    /// El texto en el idioma del teléfono; en español si no hay traducción.
    public var localized: String {
        if let en, !en.isEmpty, Locale.preferredLanguages.first?.hasPrefix("en") == true {
            return en
        }
        return es
    }
}
