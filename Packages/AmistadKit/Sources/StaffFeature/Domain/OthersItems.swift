import AmistadCore
import Foundation

/// Lo que otra cuenta dejó pendiente en este teléfono: entradas sin subir y cobros sin confirmar, y de cuándo.
public struct OthersItems: Equatable, Sendable {
    public var scans = 0
    public var charges = 0
    /// La primera y la última fecha que se conocen (lo que no se pudo leer cuenta sin fecha).
    public var first: Date?
    public var last: Date?

    public init(scans: Int = 0, charges: Int = 0, first: Date? = nil, last: Date? = nil) {
        self.scans = scans
        self.charges = charges
        self.first = first
        self.last = last
    }

    public var isEmpty: Bool { scans == 0 && charges == 0 }

    mutating func add(scans: Int = 0, charges: Int = 0, dates: [Date]) {
        self.scans += scans
        self.charges += charges
        for date in dates {
            first = first.map { min($0, date) } ?? date
            last = last.map { max($0, date) } ?? date
        }
    }

    mutating func add(_ other: OthersItems) {
        add(scans: other.scans, charges: other.charges, dates: [other.first, other.last].compactMap { $0 })
    }
}

/// Cuándo entró cada cuenta en este teléfono por última vez (su llave, `SessionAccount.accountKey`). Solo guarda y lee.
public protocol AccountPresenceStore: Sendable {
    func load() async -> [String: Date]
    func save(_ seen: [String: Date]) async -> Bool
}
