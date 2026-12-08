import AmistadCore
import AmistadDesign
import SwiftUI

/// La pestaña Mensajes: «Seguir viendo», las series, mensajes o alabanza y buscar por texto.
public struct MessagesScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: MessagesViewModel
    @State private var continueWatching: ContinueWatchingViewModel
    @State private var search = ""
    @State private var confirmsClear = false
    private let open: (MessagesDestination) -> Void

    public init(model: MessagesViewModel, continueWatching: ContinueWatchingViewModel, open: @escaping (MessagesDestination) -> Void) {
        _model = State(initialValue: model)
        _continueWatching = State(initialValue: continueWatching)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s14) {
                if model.searchText.isEmpty {
                    ContinueWatchingShelf(model: continueWatching, open: open)
                    Button {
                        open(.seriesList)
                    } label: {
                        ListRow(title: "Series", subtitle: "Mensajes en orden, episodio por episodio") {
                            Image(systemName: "rectangle.stack")
                                .foregroundStyle(palette.brandText)
                        } trailing: {
                            RowChevron()
                        }
                        .amistadCard(padding: Space.s14, radius: Radius.lg)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: Space.s8) {
                    ForEach([MessageKind.message, .worship], id: \.self) { kind in
                        Button {
                            Task { await model.select(kind) }
                        } label: {
                            FilterChip(kind == .worship ? "Alabanza" : "Mensajes", isSelected: model.kind == kind)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if model.state.value == nil || model.rows.isEmpty {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorMessage: model.state.error?.message,
                        emptyTitle: model.emptyText,
                        emptySymbol: "play.rectangle",
                        retry: { Task { await model.load() } }
                    )
                } else {
                    ForEach(model.rows) { row in
                        Button {
                            open(.message(row.message, seriesId: nil))
                        } label: {
                            MessageRowView(row: row)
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
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Mensajes")
        .searchable(text: $search, prompt: "Buscar mensajes")
        .onChange(of: search) { _, text in model.searchChanged(text) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Borrar lo que vi", role: .destructive) { confirmsClear = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Más opciones")
            }
        }
        .confirmationDialog("¿Borrar lo que viste en este teléfono?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Borrar lo que vi", role: .destructive) {
                Task { await continueWatching.clear() }
            }
        } message: {
            Text("«Seguir viendo» y los episodios vistos se borran de este teléfono.")
        }
        .refreshable { await model.load() }
        .task { await model.loadIfNeeded() }
    }
}

/// «No se pudo cargar más · Reintentar», al final de una lista cuya página siguiente no llegó.
struct LoadMoreFailedRow: View {
    @Environment(\.palette) private var palette
    let retry: () -> Void

    var body: some View {
        HStack(spacing: Space.s8) {
            Text("No se pudo cargar más")
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
            Button("Reintentar", action: retry)
                .buttonStyle(.amistad(.tint, height: .medium))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Un mensaje en una lista: la miniatura, el título y «42 min · hace 2 días».
struct MessageRowView: View {
    @Environment(\.palette) private var palette
    let row: MessageRow

    var body: some View {
        HStack(alignment: .top, spacing: Space.s12) {
            MediaThumb(imageURL: row.thumbnailURL, cornerRadius: Radius.md, playSize: 32)
                .frame(width: 148)
            VStack(alignment: .leading, spacing: Space.s4) {
                Text(row.title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Text(row.detail)
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

#Preview("Mensajes") {
    NavigationStack {
        MessagesScreen(model: .preview(), continueWatching: .preview(), open: { _ in })
    }
}

#Preview("Con error") {
    NavigationStack {
        MessagesScreen(model: .preview(.offline), continueWatching: .preview(), open: { _ in })
    }
}
