import AmistadCore
import AmistadDesign
import SwiftUI

/// El directorio de grupos: por tipo y por zona, página por página. Cada grupo abre su detalle.
public struct GroupsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: GroupsViewModel
    private let open: (GroupSummary) -> Void

    public init(model: GroupsViewModel, open: @escaping (GroupSummary) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s10) {
                filters

                if let page = model.state.value, !page.items.isEmpty {
                    ForEach(model.rows) { row in
                        Button {
                            open(row.group)
                        } label: {
                            ListRow(title: row.name, subtitle: row.detail) {
                                Avatar(name: row.name)
                            } trailing: {
                                HStack(spacing: Space.s8) {
                                    if let zone = row.zone {
                                        StatusTag(zone)
                                    }
                                    RowChevron()
                                }
                            }
                            .amistadCard()
                        }
                        .buttonStyle(.plain)
                    }
                    if model.loadMoreFailed {
                        LoadMoreFailedRow { Task { await model.loadMore() } }
                    } else if model.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await model.loadMore() }
                    }
                } else {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorSymbol: model.state.error?.symbol,
                        emptyTitle: model.emptyText,
                        emptySymbol: "person.2",
                        retry: { Task { await model.load() } }
                    )
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Grupos")
        .refreshable { await model.load() }
        // Al volver de un grupo no se recarga: se queda donde iba.
        .task { await model.loadIfNeeded() }
    }

    /// El tipo, en chips, y la zona, en un menú (las zonas salen de los grupos que ya llegaron).
    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Space.s8) {
                if !model.zones.isEmpty || model.filter.zone != nil {
                    Menu {
                        Button("Todas las zonas") { Task { await model.select(zone: nil) } }
                        ForEach(model.zones, id: \.self) { zone in
                            Button(zone) { Task { await model.select(zone: zone) } }
                        }
                    } label: {
                        FilterChip(model.filter.zone.map { "Zona \($0)" } ?? "Todas las zonas", isSelected: model.filter.zone != nil)
                    }
                    .accessibilityLabel("Zona")
                    .accessibilityValue(model.filter.zone ?? "Todas")
                }
                chip("Todos", isSelected: model.filter.type == nil) {
                    Task { await model.select(type: nil) }
                }
                ForEach(model.types, id: \.self) { type in
                    chip(type.title, isSelected: model.filter.type == type) {
                        Task { await model.select(type: type) }
                    }
                }
            }
        }
        .padding(.bottom, Space.s6)
    }

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FilterChip(title, isSelected: isSelected)
        }
        .buttonStyle(.plain)
    }
}

#Preview("Grupos") {
    NavigationStack {
        GroupsScreen(model: .preview(), open: { _ in })
    }
}

#Preview("Vacío") {
    NavigationStack {
        GroupsScreen(model: .preview(.empty), open: { _ in })
    }
}
