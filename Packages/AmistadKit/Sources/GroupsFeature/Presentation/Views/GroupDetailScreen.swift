import AmistadCore
import AmistadDesign
import SwiftUI

/// Un grupo: de qué se trata, quién lo dirige, cuándo y dónde, y «Quiero unirme» al pie. Sin teléfono ni contacto
/// de quien lo dirige, y sin mapa (el lugar es texto libre).
///
/// Las hojas («Entrar» y la confirmación) las presenta la app con `model.sheet`, porque «Entrar» es de Cuenta.
public struct GroupDetailScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: GroupDetailViewModel

    public init(model: GroupDetailViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s20) {
                VStack(alignment: .leading, spacing: Space.s4) {
                    if let overline = model.overline {
                        Text(overline)
                            .overlineStyle()
                            .foregroundStyle(palette.inkMuted)
                    }
                    Text(model.title)
                        .textStyle(.titleMd)
                        .foregroundStyle(palette.ink)
                }

                if model.isGone {
                    Banner("Este grupo ya no está en el directorio.", tone: .warning)
                } else if let error = model.detailError {
                    VStack(alignment: .leading, spacing: Space.s10) {
                        Banner(Sentences.join("No pudimos cargar todo.", error.message), tone: .warning)
                        Button("Reintentar") { Task { await model.load() } }
                            .buttonStyle(.amistad(.tint, height: .medium))
                    }
                }

                VStack(alignment: .leading, spacing: Space.s12) {
                    if let schedule = model.schedule {
                        fact(symbol: "calendar", title: schedule, subtitle: nil)
                    }
                    if let leader = model.leader {
                        fact(symbol: "person.2", title: leader, subtitle: "Lo dirige")
                    }
                    if let place = model.place {
                        fact(symbol: "mappin.and.ellipse", title: place, subtitle: model.zone)
                    } else if let zone = model.zone {
                        fact(symbol: "mappin.and.ellipse", title: zone, subtitle: "Al pedir unirte, quien dirige el grupo se pone en contacto contigo")
                    }
                }

                if let description = model.description {
                    VStack(alignment: .leading, spacing: Space.s8) {
                        SectionHeader("De qué se trata")
                        Text(description)
                            .textStyle(.body)
                            .foregroundStyle(palette.ink)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle("Grupo")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            joinBar
        }
        .task { await model.loadIfNeeded() }
    }

    @ViewBuilder
    private var joinBar: some View {
        if model.isRequested {
            Label("Solicitud enviada", systemImage: "checkmark.circle.fill")
                .textStyle(.label)
                .foregroundStyle(palette.ink)
                .frame(maxWidth: .infinity, minHeight: Size.touchMin)
                .padding(.horizontal, Space.s20)
                .padding(.vertical, Space.s12)
                .background(palette.bg)
        } else if model.canJoin {
            Button {
                model.join()
            } label: {
                HStack(spacing: Space.s8) {
                    Text("Quiero unirme")
                    Image(systemName: "arrow.right")
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.amistad(.primary, fullWidth: true))
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s12)
            .background(palette.bg)
        }
    }

    private func fact(symbol: String, title: String, subtitle: String?) -> some View {
        HStack(spacing: Space.s12) {
            IconCircle(systemName: symbol)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                if let subtitle {
                    Text(subtitle)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Grupo") {
    NavigationStack {
        GroupDetailScreen(model: .preview())
    }
}
