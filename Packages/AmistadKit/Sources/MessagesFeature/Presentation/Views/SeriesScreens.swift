import AmistadCore
import AmistadDesign
import SwiftUI

/// Las series, página por página.
public struct SeriesListScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: SeriesListViewModel
    private let open: (MessagesDestination) -> Void

    public init(model: SeriesListViewModel, open: @escaping (MessagesDestination) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s12) {
                if let page = model.state.value, !page.items.isEmpty {
                    ForEach(page.items) { series in
                        Button {
                            open(.series(series.id))
                        } label: {
                            HStack(spacing: Space.s12) {
                                MediaThumb(imageURL: webURL(series.coverUrl), cornerRadius: Radius.md, playSize: 28)
                                    .frame(width: 120)
                                VStack(alignment: .leading, spacing: Space.s4) {
                                    Text(series.title)
                                        .textStyle(.bodyStrong)
                                        .foregroundStyle(palette.ink)
                                        .multilineTextAlignment(.leading)
                                    Text(series.itemCount == 1 ? "1 episodio" : "\(series.itemCount) episodios")
                                        .textStyle(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer(minLength: 0)
                                RowChevron()
                            }
                            .contentShape(Rectangle())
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
                        emptyTitle: "Todavía no hay series",
                        emptySymbol: "rectangle.stack",
                        retry: { Task { await model.load() } }
                    )
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Series")
        .refreshable { await model.load() }
        .task { await model.loadIfNeeded() }
    }
}

/// Una serie: sus episodios en orden, cuáles ya se vieron y cuál sigue.
public struct SeriesScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: SeriesViewModel
    private let open: (MessagesDestination) -> Void

    public init(model: SeriesViewModel, open: @escaping (MessagesDestination) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s12) {
                if let series = model.state.value {
                    if let empty = model.emptyText {
                        Text(empty)
                            .textStyle(.body)
                            .foregroundStyle(palette.inkMuted)
                    }
                    if let next = model.nextEpisode {
                        Button("Ver el que sigue") {
                            open(.message(next, seriesId: series.id))
                        }
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                    }
                    ForEach(model.episodes) { episode in
                        Button {
                            open(.message(episode.message, seriesId: series.id))
                        } label: {
                            ListRow(title: episode.message.title, subtitle: "Episodio \(episode.number)") {
                                Image(systemName: episode.watched ? "checkmark.circle.fill" : "play.circle")
                                    .foregroundStyle(episode.watched ? palette.inkMuted : palette.brandText)
                            } trailing: {
                                if episode.isNext {
                                    StatusTag("Sigue", tone: .brand)
                                } else if episode.watched {
                                    StatusTag("Visto")
                                }
                            }
                            .amistadCard(padding: Space.s14, radius: Radius.lg)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(episode.watched ? "\(episode.message.title), visto" : episode.message.title)
                    }
                } else {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorSymbol: model.state.error?.symbol,
                        emptyTitle: "",
                        emptySymbol: "rectangle.stack",
                        retry: { Task { await model.load() } }
                    )
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task(id: model.reloadKey) { await model.loadIfChanged() }
    }
}
