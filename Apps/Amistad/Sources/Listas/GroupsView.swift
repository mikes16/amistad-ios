import AmistadAPI
import AmistadDesign
import SwiftUI

/// El directorio de grupos. La dirección exacta se comparte al unirse, no aquí.
struct GroupsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.palette) private var palette
    @StateObject private var list = PagedList<GroupSummary>()

    private static let weekdays = ["Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo"]

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                if list.items.isEmpty {
                    ListStatus(
                        isLoading: list.isLoading,
                        errorMessage: list.errorMessage,
                        emptyTitle: "Todavía no hay grupos",
                        emptySymbol: "person.2",
                        retry: { Task { await reload() } }
                    )
                } else {
                    ForEach(list.items) { group in
                        ListRow(title: group.name, subtitle: detail(of: group)) {
                            Avatar(name: group.name)
                        } trailing: {
                            if let zone = group.zone, !zone.isEmpty {
                                StatusTag(zone)
                            }
                        }
                        .amistadCard()
                    }
                    if list.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await list.loadMore { try await environment.api.groups(after: $0) } }
                    }
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Grupos")
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        await list.reload { try await environment.api.groups(after: $0) }
    }

    /// «Miércoles · 8:00 p.m. · Grupos pequeños»
    private func detail(of group: GroupSummary) -> String {
        var parts: [String] = []
        if let weekday = group.weekday, (1...7).contains(weekday) {
            parts.append(Self.weekdays[weekday - 1])
        }
        if let time = Fmt.time(clock: group.time) {
            parts.append(time)
        }
        parts.append(group.type.title)
        return parts.joined(separator: " · ")
    }
}
