import AmistadCore
import Foundation
import Observation

/// El directorio de grupos.
@MainActor
@Observable
public final class GroupsViewModel {
    public private(set) var state: ViewState<PagedItems<GroupSummary>> = .loading

    private let repository: any GroupsRepository
    private var isLoadingMore = false

    public init(repository: any GroupsRepository) {
        self.repository = repository
    }

    /// Los grupos con sus textos listos.
    public var rows: [GroupRow] {
        (state.value?.items ?? []).map(GroupRow.init)
    }

    /// Hay más grupos que pedir al llegar al final.
    public var hasMore: Bool { state.value?.hasMore ?? false }

    /// Pide la primera página y reemplaza lo que había.
    public func load() async {
        state.startLoading()
        do {
            state.replace(with: try await repository.groups(after: nil))
        } catch {
            state.fail(with: error)
        }
    }

    /// Pide la página que sigue. Si falla se queda con lo que tenía; al volver a llegar al final lo intenta de nuevo.
    public func loadMore() async {
        guard !isLoadingMore, let cursor = state.value?.nextCursor else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let page = try? await repository.groups(after: cursor) {
            state.append(page, after: cursor)
        }
    }
}

/// Un grupo en el directorio.
public struct GroupRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// «Miércoles · 8:00 p.m. · Grupos pequeños».
    public let detail: String
    /// La zona, si tiene.
    public let zone: String?

    private static let weekdays = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]

    init(_ group: GroupSummary) {
        id = group.id
        name = group.name
        var parts: [String] = []
        if let weekday = group.weekday, (1...7).contains(weekday) {
            parts.append(Self.weekdays[weekday - 1])
        }
        if let time = Fmt.time(clock: group.time) {
            parts.append(time)
        }
        parts.append(group.type.title)
        detail = parts.joined(separator: " · ")
        zone = group.zone.flatMap { $0.isEmpty ? nil : $0 }
    }
}
