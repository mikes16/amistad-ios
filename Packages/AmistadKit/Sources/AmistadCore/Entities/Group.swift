import Foundation

public enum GroupType: String, Sendable {
    case smallGroup = "small_group"
    case ministry
    case `class`
    case other
    case unknown

    public init(apiValue: String) {
        self = GroupType(rawValue: apiValue) ?? .unknown
    }

    /// Los tipos en el orden en que se muestran.
    public static let shown: [GroupType] = [.smallGroup, .ministry, .class, .other]

    public var title: String {
        switch self {
        case .smallGroup: return "Grupos pequeños"
        case .ministry: return "Ministerios"
        case .class: return "Clases"
        case .other, .unknown: return "Otros"
        }
    }
}

/// Un grupo del directorio. Lo usan Inicio y Grupos.
public struct GroupSummary: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let type: GroupType
    public let zone: String?
    /// Día ISO: 1 = lunes … 7 = domingo.
    public let weekday: Int?
    /// `HH:MM`.
    public let time: String?
    public let place: String?
    public let leaderName: String?

    public init(
        id: String,
        name: String,
        type: GroupType,
        zone: String?,
        weekday: Int?,
        time: String?,
        place: String?,
        leaderName: String?
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.zone = zone
        self.weekday = weekday
        self.time = time
        self.place = place
        self.leaderName = leaderName
    }
}
