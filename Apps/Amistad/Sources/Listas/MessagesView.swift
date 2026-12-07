import AmistadAPI
import AmistadDesign
import SwiftUI

/// Los mensajes del canal, del más reciente al más antiguo. Se abren en YouTube.
struct MessagesView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @StateObject private var list = PagedList<MessageSummary>()

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s14) {
                if list.items.isEmpty {
                    ListStatus(
                        isLoading: list.isLoading,
                        errorMessage: list.errorMessage,
                        emptyTitle: "Todavía no hay mensajes",
                        emptySymbol: "play.rectangle",
                        retry: { Task { await reload() } }
                    )
                } else {
                    ForEach(list.items) { message in
                        Button {
                            if let url = webURL(message.url) {
                                openURL(url)
                            }
                        } label: {
                            HStack(alignment: .top, spacing: Space.s12) {
                                MediaThumb(
                                    imageURL: webURL(message.thumbnailUrl),
                                    cornerRadius: Radius.md,
                                    playSize: 32
                                )
                                .frame(width: 148)
                                VStack(alignment: .leading, spacing: Space.s4) {
                                    Text(message.title)
                                        .textStyle(.bodyStrong)
                                        .foregroundStyle(palette.ink)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                    Text(detail(of: message))
                                        .textStyle(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if list.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await list.loadMore { try await environment.api.messages(after: $0) } }
                    }
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Mensajes")
        .refreshable { await reload() }
        .task { await reload() }
    }

    private func reload() async {
        await list.reload { try await environment.api.messages(after: $0) }
    }

    private func detail(of message: MessageSummary) -> String {
        var parts: [String] = []
        if let seconds = message.durationSeconds {
            parts.append(Fmt.duration(seconds: seconds))
        }
        if let published = message.publishedAt {
            parts.append(Fmt.relative(published))
        }
        return parts.joined(separator: " · ")
    }
}
