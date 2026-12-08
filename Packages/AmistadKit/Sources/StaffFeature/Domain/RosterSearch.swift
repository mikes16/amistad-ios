import AmistadCore
import Foundation

/// Lo que se busca en la lista: un nombre (cada palabra, sin acentos ni mayúsculas) o los últimos 4 dígitos del
/// celular de contacto. Las mismas reglas que `staffSearch`, con lo que la lista guardada tiene: del celular solo
/// los últimos 4 dígitos.
public enum RosterQuery: Hashable, Sendable {
    case name([String])
    /// Los últimos 4 dígitos de lo escrito.
    case phone(String)

    /// Por qué no se puede buscar todavía lo escrito.
    public enum Problem: Error, Hashable, Sendable {
        case tooShortName
        case tooFewDigits

        public var message: String {
            switch self {
            case .tooShortName: "Escribe al menos 2 letras."
            case .tooFewDigits: "Escribe al menos 4 dígitos del celular."
            }
        }
    }

    /// Lo escrito como búsqueda. `nil` si no hay nada escrito (se ve toda la lista).
    public static func parse(_ text: String) -> Result<RosterQuery, Problem>? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.unicodeScalars.allSatisfy({ phoneCharacters.contains($0) }) {
            let digits = trimmed.unicodeScalars.filter { ("0"..."9").contains($0) }.map(String.init).joined()
            guard digits.count >= 4 else { return .failure(.tooFewDigits) }
            return .success(.phone(String(digits.suffix(4))))
        }
        let words = normalize(trimmed).split(separator: " ").map(String.init)
        guard words.joined().count >= 2 else { return .failure(.tooShortName) }
        return .success(.name(words))
    }

    /// Sin acentos, en minúsculas y con un solo espacio entre palabras: como compara la API (`people_search_name`).
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_MX"))
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static let phoneCharacters = CharacterSet(charactersIn: "0123456789 ()+.-")
}

/// La lista lista para mostrar y buscar: ordenada por a nombre de quién está, con los nombres ya normalizados una
/// sola vez (buscar no vuelve a normalizar 5 000 registros en cada letra).
public struct RosterIndex: Sendable {
    private struct Entry: Sendable {
        let registration: RosterRegistration
        /// El nombre de contacto y el de cada persona (también las que ya no ocupan lugar), normalizados.
        let names: [String]
    }

    private let entries: [Entry]

    public init(_ registrations: [RosterRegistration]) {
        entries = registrations
            .map { registration in
                Entry(
                    registration: registration,
                    names: [RosterQuery.normalize(registration.contactName)]
                        + registration.attendees.map { RosterQuery.normalize($0.name) }
                )
            }
            .sorted { ($0.names[0], $0.registration.id) < ($1.names[0], $1.registration.id) }
    }

    /// Toda la lista, por nombre.
    public var all: [RosterRegistration] { entries.map(\.registration) }

    public var count: Int { entries.count }

    /// Los registros que coinciden, por nombre: con un nombre, los que tienen todas las palabras en un mismo nombre
    /// (el de contacto o el de una persona); con un celular, los que terminan en esos 4 dígitos.
    public func search(_ query: RosterQuery) -> [RosterRegistration] {
        switch query {
        case .name(let words):
            return entries.filter { entry in
                entry.names.contains { name in words.allSatisfy { name.contains($0) } }
            }.map(\.registration)
        case .phone(let last4):
            return entries.filter { $0.registration.phoneLast4 == last4 }.map(\.registration)
        }
    }
}
