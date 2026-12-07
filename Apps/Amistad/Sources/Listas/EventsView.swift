import AmistadAPI
import AmistadDesign
import SwiftUI

/// Los eventos que vienen, del más próximo al más lejano.
struct EventsView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.palette) private var palette
    @StateObject private var list = PagedList<EventCard>()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                if list.items.isEmpty {
                    ListStatus(
                        isLoading: list.isLoading,
                        errorMessage: list.errorMessage,
                        emptyTitle: "No hay eventos próximos",
                        emptySymbol: "calendar",
                        retry: { Task { await reload() } }
                    )
                } else {
                    ForEach(list.items) { event in
                        NavigationLink {
                            EventDetailView(event: event)
                        } label: {
                            EventRow(event: event)
                        }
                        .buttonStyle(.plain)
                    }
                    if list.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await list.loadMore { try await environment.api.events(after: $0) } }
                    }
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Eventos")
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        await list.reload { try await environment.api.events(after: $0) }
    }
}

/// Lo esencial de un evento: cuándo, dónde y de qué se trata.
struct EventDetailView: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    let event: EventCard

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                if let image = webURL(event.imageUrl) {
                    palette.media
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            AsyncImage(url: image) { loaded in
                                loaded.resizable().scaledToFill()
                            } placeholder: {
                                Color.clear
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
                }

                VStack(alignment: .leading, spacing: Space.s6) {
                    Text(event.category.name.localized)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    Text(event.title.localized)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                    if event.status == .cancelled {
                        StatusTag("Cancelado", tone: .warning)
                    }
                }

                VStack(spacing: 0) {
                    ForEach(event.days) { day in
                        ListRow(
                            title: day.date.date.map(Fmt.longDay) ?? day.date.iso,
                            subtitle: Fmt.times(of: day)
                        ) {
                            Image(systemName: "calendar")
                                .foregroundStyle(palette.inkMuted)
                        } trailing: {
                            EmptyView()
                        }
                        .padding(.vertical, Space.s8)
                    }
                    if let place = event.location {
                        ListRow(
                            title: place.name.localized,
                            subtitle: place.room?.localized ?? place.address
                        ) {
                            Image(systemName: "mappin.and.ellipse")
                                .foregroundStyle(palette.inkMuted)
                        } trailing: {
                            EmptyView()
                        }
                        .padding(.vertical, Space.s8)
                    }
                }
                .amistadCard(padding: Space.s14)

                if let summary = event.summary?.localized, !summary.isEmpty {
                    Text(summary)
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let maps = webURL(event.location?.mapsUrl) {
                Button("Cómo llegar") { openURL(maps) }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                    .padding(.horizontal, Space.s20)
                    .padding(.vertical, Space.s12)
                    .background(palette.bg)
            }
        }
    }
}
