import AmistadCore
import AmistadDesign
import SwiftUI

/// Un aviso completo. Es a donde lleva la notificación.
///
/// Las direcciones del cuerpo se pueden tocar; un aviso de un evento ofrece «Ver el evento». Lo que es una pantalla de
/// la app se abre en la app: la pantalla no sabe dónde, la app lo decide con `open` (`LinkTarget`).
public struct AnnouncementDetailScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: AnnouncementDetailViewModel
    private let open: (LinkTarget) -> Void

    public init(model: AnnouncementDetailViewModel, open: @escaping (LinkTarget) -> Void) {
        _model = State(initialValue: model)
        self.open = open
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
                    Text(Self.attributed(detail.bodyParts))
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)
                        .tint(palette.brandText)
                        .textSelection(.enabled)
                    if let event = model.eventTarget {
                        Button("Ver el evento") { open(event) }
                            .buttonStyle(AmistadButtonStyle(.tonal, fullWidth: true))
                            .padding(.top, Space.s8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s20)
            } else if let error = model.state.error {
                ContentUnavailableView {
                    Label(error.title, systemImage: error.symbol)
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
        .toolbar {
            if let url = model.state.value?.shareURL {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: url) {
                        Label("Compartir", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        // Una dirección del cuerpo que es de la app se abre en la app; lo demás, en el navegador.
        .environment(\.openURL, OpenURLAction { url in
            let target = model.target(for: url)
            if case .web = target { return .systemAction }
            open(target)
            return .handled
        })
        .task { await model.load() }
    }

    /// El cuerpo con sus direcciones como enlaces.
    private static func attributed(_ parts: [TextPart]) -> AttributedString {
        var text = AttributedString()
        for part in parts {
            switch part {
            case .text(let plain):
                text += AttributedString(plain)
            case .link(let shown, let url):
                var link = AttributedString(shown)
                link.link = url
                link.underlineStyle = .single
                text += link
            }
        }
        return text
    }
}

#Preview("Desde el buzón") {
    NavigationStack {
        AnnouncementDetailScreen(model: .preview(announcement: Announcement.samples[0]), open: { _ in })
    }
}

#Preview("Desde una notificación") {
    NavigationStack {
        AnnouncementDetailScreen(model: .preview(id: "an_2"), open: { _ in })
    }
}
