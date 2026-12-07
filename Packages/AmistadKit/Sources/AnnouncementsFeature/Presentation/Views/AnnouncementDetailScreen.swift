import AmistadCore
import AmistadDesign
import SwiftUI

/// Un aviso completo. Es a donde lleva la notificación.
public struct AnnouncementDetailScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: AnnouncementDetailViewModel

    public init(model: AnnouncementDetailViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            if let detail = model.state.value {
                VStack(alignment: .leading, spacing: Space.s14) {
                    Text(detail.audience)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    Text(detail.title)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                    Text(detail.sent)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                    Text(detail.body)
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s20)
            } else if let error = model.state.error {
                ContentUnavailableView {
                    Label("No se pudo cargar", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error.message)
                } actions: {
                    Button("Reintentar") {
                        Task { await model.load() }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 48)
            }
        }
        .background(palette.bg)
        .navigationTitle("Aviso")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }
}

#Preview("Desde el buzón") {
    NavigationStack {
        AnnouncementDetailScreen(model: .preview(announcement: Announcement.samples[0]))
    }
}

#Preview("Desde una notificación") {
    NavigationStack {
        AnnouncementDetailScreen(model: .preview(id: "an_2"))
    }
}
