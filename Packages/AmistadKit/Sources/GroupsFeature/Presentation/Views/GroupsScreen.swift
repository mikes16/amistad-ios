import AmistadCore
import AmistadDesign
import SwiftUI

/// El directorio de grupos. La dirección exacta se comparte al unirse, no aquí.
public struct GroupsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: GroupsViewModel

    public init(model: GroupsViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                if model.state.value == nil {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorMessage: model.state.error?.message,
                        emptyTitle: "Todavía no hay grupos",
                        emptySymbol: "person.2",
                        retry: { Task { await model.load() } }
                    )
                } else {
                    ForEach(model.rows) { group in
                        ListRow(title: group.name, subtitle: group.detail) {
                            Avatar(name: group.name)
                        } trailing: {
                            if let zone = group.zone {
                                StatusTag(zone)
                            }
                        }
                        .amistadCard()
                    }
                    if model.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await model.loadMore() }
                    }
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Grupos")
        .refreshable { await model.load() }
        .task { await model.load() }
    }
}

#Preview("Grupos") {
    NavigationStack {
        GroupsScreen(model: .preview())
    }
}

#Preview("Vacío") {
    NavigationStack {
        GroupsScreen(model: .preview(repository: FakeGroupsRepository(groups: [])))
    }
}
