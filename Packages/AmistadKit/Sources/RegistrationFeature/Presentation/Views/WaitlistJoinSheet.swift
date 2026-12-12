import AmistadCore
import AmistadDesign
import SwiftUI

/// «Anotarme en la lista de espera»: la función llena (si hay varias) y cuántos lugares. La barra la abre y la
/// cierra cuando ya quedó anotada.
public struct WaitlistJoinSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: WaitlistJoinViewModel

    public init(model: WaitlistJoinViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s14) {
                    Text("Si se libera un lugar para tu grupo, te lo apartamos y te avisamos para que te registres.")
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)

                    if let sessionText = model.sessionText {
                        Text(sessionText)
                            .textStyle(.bodyStrong)
                            .foregroundStyle(palette.ink)
                    }
                    if model.sessions.count > 1 {
                        SectionHeader("Función")
                        VStack(spacing: 0) {
                            ForEach(model.sessions) { option in
                                Button {
                                    model.selectSession(option.id)
                                } label: {
                                    ListRow(title: option.title, subtitle: option.subtitle) {
                                        IconImage(model.sessionId == option.id ? .done : .unselected, filled: model.sessionId == option.id)
                                            .foregroundStyle(model.sessionId == option.id ? palette.brand : palette.borderStrong)
                                    } trailing: {
                                        EmptyView()
                                    }
                                    .padding(.vertical, Space.s6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(model.sessionId == option.id ? .isSelected : [])
                            }
                        }
                        .amistadCard(padding: Space.s14)
                    }

                    SectionHeader("Lugares")
                    Stepper(
                        model.partySizeText,
                        value: Binding(get: { model.partySize }, set: { model.setPartySize($0) }),
                        in: 1...model.maxPartySize
                    )
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .amistadCard(padding: Space.s14)

                    if let problem = model.problem {
                        Banner(problem, tone: .warning)
                    }
                }
                .padding(Space.s20)
            }
            .background(palette.bg)
            .navigationTitle("Lista de espera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancelar") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await model.join() }
                } label: {
                    if model.isJoining {
                        ProgressView()
                    } else {
                        Text("Anotarme")
                    }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(!model.canJoin)
                .padding(.horizontal, Space.s20)
                .padding(.vertical, Space.s12)
                .background(palette.bg)
            }
        }
        .interactiveDismissDisabled(model.isJoining)
    }
}
