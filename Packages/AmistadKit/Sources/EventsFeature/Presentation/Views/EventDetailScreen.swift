import AmistadCore
import AmistadDesign
import SwiftUI

/// Lo esencial de un evento: cuándo, dónde y de qué se trata.
public struct EventDetailScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var model: EventDetailViewModel

    public init(model: EventDetailViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        let detail = model.detail
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                if let image = detail.imageURL {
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
                    Text(detail.overline)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    Text(detail.title)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                    if detail.isCancelled {
                        StatusTag("Cancelado", tone: .warning)
                    }
                }

                VStack(spacing: 0) {
                    ForEach(detail.days) { day in
                        ListRow(title: day.title, subtitle: day.subtitle) {
                            Image(systemName: "calendar")
                                .foregroundStyle(palette.inkMuted)
                        } trailing: {
                            EmptyView()
                        }
                        .padding(.vertical, Space.s8)
                    }
                    if let place = detail.place {
                        ListRow(title: place.title, subtitle: place.subtitle) {
                            Image(systemName: "mappin.and.ellipse")
                                .foregroundStyle(palette.inkMuted)
                        } trailing: {
                            EmptyView()
                        }
                        .padding(.vertical, Space.s8)
                    }
                }
                .amistadCard(padding: Space.s14)

                if let summary = detail.summary {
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
            if let maps = detail.mapsURL {
                Button("Cómo llegar") { openURL(maps) }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                    .padding(.horizontal, Space.s20)
                    .padding(.vertical, Space.s12)
                    .background(palette.bg)
            }
        }
    }
}

#Preview {
    NavigationStack {
        EventDetailScreen(model: EventDetailViewModel(event: EventCard.samples[0]))
    }
}
