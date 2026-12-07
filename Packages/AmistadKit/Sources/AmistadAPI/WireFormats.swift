import AmistadCore
import Foundation

// Formas que se repiten en todo el schema de la API: el texto en dos idiomas, la página de una lista y el
// escalar `Date`. Cada funcionalidad arma sus DTOs con estas piezas, en vez de repetirlas seis veces.
// No son modelos de negocio: son el formato en que la API manda valores de `AmistadCore`.

/// `LocalizedText` como llega en la respuesta.
public struct LocalizedTextDTO: Decodable, Sendable {
    public let es: String
    public let en: String?

    public func toDomain() -> LocalizedText {
        LocalizedText(es: es, en: en)
    }
}

/// `PageInfo` como llega en la respuesta.
public struct PageInfoDTO: Decodable, Sendable {
    public let endCursor: String?
    public let hasNextPage: Bool

    public func toDomain() -> PageInfo {
        PageInfo(endCursor: endCursor, hasNextPage: hasNextPage)
    }
}

/// Una página de una lista (`nodes` + `pageInfo`), con el DTO de cada nodo.
public struct PageDTO<Node: Decodable>: Decodable {
    public let nodes: [Node]
    public let pageInfo: PageInfoDTO

    public func toDomain<Entity>(_ transform: (Node) throws -> Entity) rethrows -> Page<Entity> {
        Page(nodes: try nodes.map(transform), pageInfo: pageInfo.toDomain())
    }
}

extension PageDTO: Sendable where Node: Sendable {}

/// El escalar `Date` de la API: un día del calendario, `YYYY-MM-DD`.
public struct DayDTO: Decodable, Sendable {
    public let value: CalendarDay

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let value = CalendarDay(iso: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Día no reconocido: \(text)")
        }
        self.value = value
    }
}
