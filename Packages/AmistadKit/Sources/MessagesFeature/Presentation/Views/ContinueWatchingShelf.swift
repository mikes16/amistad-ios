import AmistadCore
import AmistadDesign
import SwiftUI

/// «Seguir viendo»: lo empezado en este teléfono, con su barra de avance. Sin nada, no se pinta. La usan la pestaña
/// Mensajes e Inicio (por el hueco que la app llena).
public struct ContinueWatchingShelf: View {
    @Environment(\.palette) private var palette
    private let model: ContinueWatchingViewModel
    private let open: (MessagesDestination) -> Void

    public init(model: ContinueWatchingViewModel, open: @escaping (MessagesDestination) -> Void) {
        self.model = model
        self.open = open
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s10) {
            if model.rows.isEmpty {
                // Sin nada que seguir viendo no se pinta, pero la vista sigue ahí para cargar.
                Color.clear.frame(height: 0)
            } else {
                SectionHeader("Seguir viendo")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Space.s12) {
                        ForEach(model.rows) { row in
                            Button {
                                open(.message(row.message, seriesId: nil))
                            } label: {
                                VStack(alignment: .leading, spacing: Space.s6) {
                                    MediaThumb(imageURL: row.thumbnailURL, cornerRadius: Radius.md, playSize: 32, progress: row.fraction)
                                    Text(row.title)
                                        .textStyle(.bodyStrong)
                                        .foregroundStyle(palette.ink)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    if let remaining = row.remaining {
                                        Text(remaining)
                                            .textStyle(.caption)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                                .frame(width: 208, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        // Al aparecer y cuando cambia lo guardado; si nada cambió, no se vuelve a pedir.
        .task(id: model.reloadKey) { await model.loadIfChanged() }
    }
}
