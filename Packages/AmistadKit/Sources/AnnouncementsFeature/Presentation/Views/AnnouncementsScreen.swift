import AmistadCore
import AmistadDesign
import SwiftUI

/// El buzón de avisos: lo que la iglesia mandó, del más nuevo al más viejo.
public struct AnnouncementsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: AnnouncementsViewModel
    private let open: (Announcement) -> Void
    private let openSettings: () -> Void

    /// - Parameters:
    ///   - open: se tocó un aviso.
    ///   - openSettings: se tocó la campana de notificaciones.
    public init(model: AnnouncementsViewModel, open: @escaping (Announcement) -> Void, openSettings: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.open = open
        self.openSettings = openSettings
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s14) {
                if model.state.value == nil {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorIcon: model.state.error?.icon,
                        emptyTitle: "Todavía no hay avisos",
                        emptyIcon: .announcements,
                        retry: { Task { await model.load() } }
                    )
                } else {
                    if model.showsFilters {
                        filters
                    }
                    ForEach(model.sections) { section in
                        Text(section.title)
                            .overlineStyle()
                            .foregroundStyle(palette.inkMuted)
                            .padding(.horizontal, Space.s20)
                            .padding(.top, Space.s8)
                        VStack(spacing: Space.s10) {
                            ForEach(section.rows) { row in
                                Button {
                                    open(row.announcement)
                                } label: {
                                    AnnouncementRowView(row: row)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, Space.s20)
                    }
                    if model.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await model.loadMore() }
                    }
                }
            }
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Avisos")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openSettings) {
                    IconImage(.bellBadge, size: .toolbar)
                }
                .accessibilityLabel("Notificaciones")
            }
        }
        .refreshable { await model.load() }
        // Al abrir, y otra vez si cambia la sesión: lo leído es de cada cuenta.
        .task(id: model.sessionGeneration) { await model.load() }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s8) {
                Button {
                    model.selectedCategory = nil
                } label: {
                    FilterChip("Todos", isSelected: model.selectedCategory == nil)
                }
                ForEach(model.categories, id: \.self) { name in
                    Button {
                        model.selectedCategory = name
                    } label: {
                        FilterChip(name, isSelected: model.selectedCategory == name)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.s20)
        }
        .scrollIndicators(.hidden)
    }
}

private struct AnnouncementRowView: View {
    @Environment(\.palette) private var palette
    let row: AnnouncementRow

    var body: some View {
        HStack(alignment: .top, spacing: Space.s12) {
            VStack(alignment: .leading, spacing: Space.s4) {
                Text(row.overline)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(row.title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                Text(row.body)
                    .textStyle(.callout)
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if row.isUnread {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 8, height: 8)
                    .padding(.top, Space.s6)
                    .accessibilityLabel("Sin leer")
            }
        }
        .amistadCard()
        .contentShape(Rectangle())
    }
}

#Preview("Buzón") {
    NavigationStack {
        AnnouncementsScreen(model: .preview(), open: { _ in }, openSettings: {})
    }
}

#Preview("Vacío") {
    NavigationStack {
        AnnouncementsScreen(model: .preview(.empty), open: { _ in }, openSettings: {})
    }
}

#Preview("Con error") {
    NavigationStack {
        AnnouncementsScreen(model: .preview(.offline), open: { _ in }, openSettings: {})
    }
}
