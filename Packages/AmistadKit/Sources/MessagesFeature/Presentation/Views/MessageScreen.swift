import AmistadCore
import AmistadDesign
import SwiftUI

/// Un mensaje: el reproductor arriba, título, fecha, descripción con enlaces, «Compartir» y los episodios que
/// siguen. El reproductor lo pone la app (`player`): este módulo no importa la librería. La app le pasa los
/// avisos del reproductor a `model.handle(_:)`.
public struct MessageScreen<Player: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: MessageViewModel
    private let player: (PlaybackRequest, @escaping (PlaybackEvent) -> Void) -> Player
    private let open: (MessagesDestination) -> Void

    /// - Parameters:
    ///   - player: el reproductor de la app para lo que pide `PlaybackRequest`; avisa con el closure.
    ///   - open: otro episodio.
    public init(
        model: MessageViewModel,
        open: @escaping (MessagesDestination) -> Void,
        @ViewBuilder player: @escaping (PlaybackRequest, @escaping (PlaybackEvent) -> Void) -> Player
    ) {
        _model = State(initialValue: model)
        self.player = player
        self.open = open
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                playerArea
                if let note = model.resumeNote {
                    HStack {
                        Text(note)
                            .textStyle(.caption)
                            .foregroundStyle(palette.inkMuted)
                        Spacer()
                        Button("Empezar de nuevo") { model.startOver() }
                            .buttonStyle(.amistad(.tint, height: .medium))
                    }
                }
                if let next = model.nextEpisode {
                    Button {
                        open(model.destination(for: next))
                    } label: {
                        ListRow(title: next.title, subtitle: "Ver el siguiente episodio") {
                            Image(systemName: "play.circle.fill")
                                .foregroundStyle(palette.brandText)
                        } trailing: {
                            RowChevron()
                        }
                        .amistadCard(padding: Space.s14, radius: Radius.lg)
                    }
                    .buttonStyle(.plain)
                }
                Text(model.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if let detail = model.detail {
                    Text(detail)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                if let url = model.shareURL, !model.isLive {
                    ShareLink(item: url) {
                        Label("Compartir", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.amistad(.tonal, height: .medium))
                }
                if !model.description.isEmpty {
                    Text(Self.attributed(model.description))
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)
                        .tint(palette.brandText)
                }
                if let error = model.state.error {
                    Banner(error.message, tone: .warning)
                }
                if let unavailable = model.unavailable {
                    Banner(unavailable, tone: .warning)
                }
                if !model.nextEpisodes.isEmpty, model.nextEpisode == nil {
                    SectionHeader("Siguen en la serie")
                    ForEach(model.nextEpisodes) { episode in
                        Button {
                            open(model.destination(for: episode))
                        } label: {
                            MessageRowView(row: MessageRow(episode, now: Date()))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle(model.isLive ? "En vivo" : "Mensaje")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadIfNeeded() }
        // Al dejar de verse (otra pantalla encima, otra pestaña) se pausa y se guarda; al pasar a segundo plano solo
        // se guarda (el sistema detiene el audio del teléfono, y AirPlay sigue). La pantalla completa del sistema no
        // cambia ninguna de las dos: no pausa.
        .onAppear { Task { await model.visibilityChanged(true) } }
        .onDisappear { Task { await model.visibilityChanged(false) } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                Task { await model.movedToBackground() }
            }
        }
    }

    @ViewBuilder
    private var playerArea: some View {
        if model.playerFailed {
            VStack(alignment: .leading, spacing: Space.s10) {
                Banner("Este video no se puede ver aquí.", tone: .warning)
                HStack(spacing: Space.s10) {
                    Button("Reintentar") { model.retryPlayer() }
                        .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                    if let url = model.youtubeURL {
                        Button("Abrir en YouTube") { openURL(url) }
                            .buttonStyle(.amistad(.primary, height: .medium, fullWidth: true))
                    }
                }
            }
        } else if let request = model.playback {
            player(request) { event in
                Task { await model.handle(event) }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .id(request.key)
        } else if model.showsPlayerPlaceholder {
            ProgressView()
                .frame(maxWidth: .infinity)
                .aspectRatio(16 / 9, contentMode: .fit)
        }
    }

    /// La descripción con sus enlaces tocables.
    private static func attributed(_ parts: [TextPart]) -> AttributedString {
        parts.reduce(into: AttributedString()) { result, part in
            switch part {
            case .text(let text):
                result += AttributedString(text)
            case .link(let text, let url):
                var link = AttributedString(text)
                link.link = url
                result += link
            }
        }
    }
}
