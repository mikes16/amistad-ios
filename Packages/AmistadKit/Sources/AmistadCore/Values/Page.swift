import Foundation

public struct PageInfo: Hashable, Sendable {
    public let endCursor: String?
    public let hasNextPage: Bool

    public init(endCursor: String?, hasNextPage: Bool) {
        self.endCursor = endCursor
        self.hasNextPage = hasNextPage
    }

    /// La última página: no hay más que pedir.
    public static let last = PageInfo(endCursor: nil, hasNextPage: false)
}

/// Una página de una lista: `first` + `after` para pedir la siguiente.
public struct Page<Node> {
    public let nodes: [Node]
    public let pageInfo: PageInfo

    public init(nodes: [Node], pageInfo: PageInfo) {
        self.nodes = nodes
        self.pageInfo = pageInfo
    }

    /// Corta una lista completa en páginas de `first`, como lo hace la API. El cursor es la posición.
    /// Lo usan los repositorios falsos de las vistas previas y las pruebas.
    public init(slicing all: [Node], first: Int, after cursor: String?) {
        let start = cursor.flatMap(Int.init).map { min($0, all.count) } ?? 0
        let end = min(start + max(first, 0), all.count)
        self.init(
            nodes: Array(all[start..<end]),
            pageInfo: PageInfo(endCursor: end < all.count ? String(end) : nil, hasNextPage: end < all.count)
        )
    }
}

extension Page: Equatable where Node: Equatable {}
extension Page: Hashable where Node: Hashable {}
extension Page: Sendable where Node: Sendable {}

/// Lo que ya llegó de una lista por páginas y dónde sigue.
public struct PagedItems<Item> {
    public private(set) var items: [Item]
    public private(set) var pageInfo: PageInfo

    /// La primera página.
    public init(_ page: Page<Item>) {
        items = page.nodes
        pageInfo = page.pageInfo
    }

    /// La API dice que hay más.
    public var hasMore: Bool { pageInfo.hasNextPage }

    /// El cursor para pedir la página que sigue; `nil` si no hay más.
    public var nextCursor: String? {
        hasMore ? pageInfo.endCursor : nil
    }

    /// Agrega la página que sigue al final.
    public mutating func append(_ page: Page<Item>) {
        items.append(contentsOf: page.nodes)
        pageInfo = page.pageInfo
    }
}

extension PagedItems: Equatable where Item: Equatable {}
extension PagedItems: Sendable where Item: Sendable {}
