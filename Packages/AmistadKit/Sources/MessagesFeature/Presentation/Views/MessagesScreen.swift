import AmistadCore
import AmistadDesign
import SwiftUI

/// Los mensajes del canal, del más reciente al más antiguo. Se abren en YouTube.
public struct MessagesScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var model: MessagesViewModel

    public init(model: MessagesViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s14) {
                if model.state.value == nil {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorMessage: model.state.error?.message,
                        emptyTitle: "Todavía no hay mensajes",
                        emptySymbol: "play.rectangle",
                        retry: { Task { await model.load() } }
                    )
                } else {
                    ForEach(model.rows) { message in
                        Button {
                            if let url = message.url {
                                openURL(url)
                            }
                        } label: {
                            HStack(alignment: .top, spacing: Space.s12) {
                                MediaThumb(imageURL: message.thumbnailURL, cornerRadius: Radius.md, playSize: 32)
                                    .frame(width: 148)
                                VStack(alignment: .leading, spacing: Space.s4) {
                                    Text(message.title)
                                        .textStyle(.bodyStrong)
                                        .foregroundStyle(palette.ink)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                    Text(message.detail)
                                        .textStyle(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
        .navigationTitle("Mensajes")
        .refreshable { await model.load() }
        .task { await model.load() }
    }
}

#Preview("Mensajes") {
    NavigationStack {
        MessagesScreen(model: .preview())
    }
}

#Preview("Con error") {
    NavigationStack {
        MessagesScreen(model: .preview(repository: FakeMessagesRepository(failing: true)))
    }
}
