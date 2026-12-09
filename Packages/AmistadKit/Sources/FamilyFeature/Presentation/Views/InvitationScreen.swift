import AmistadCore
import AmistadDesign
import SwiftUI

/// «¿Eres tú?»: quién me invita a su familia y con qué nombre me dio de alta, qué pasa al aceptar y «Sí, soy yo.
/// Unirme» (con su confirmación). Después, «Ya estás en la familia» o por qué no se pudo.
///
/// «Entrar» lo presenta la app (`model.sheet`). `openFamily` y `openMyEvents` los pone la app: llevan a «Mi familia»
/// y a «Mis eventos».
public struct InvitationScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: InvitationViewModel
    private let openFamily: () -> Void
    private let openMyEvents: () -> Void

    public init(model: InvitationViewModel, openFamily: @escaping () -> Void, openMyEvents: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.openFamily = openFamily
        self.openMyEvents = openMyEvents
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s16) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle("Invitación")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            footer
        }
        .task(id: model.previewKey) { await model.load() }
        .confirmationDialog("¿Unir tu cuenta a esta familia?", isPresented: $model.isConfirming, titleVisibility: .visible) {
            Button("Sí, unirme") {
                Task { await model.accept() }
            }
        } message: {
            Text([model.nameNote ?? "Tu cuenta toma el lugar de la persona invitada en esa familia.", model.registrationsNote]
                .compactMap { $0 }.joined(separator: " "))
        }
    }

    @ViewBuilder
    private var content: some View {
        if let outcome = model.outcome {
            switch outcome {
            case .joined(let members):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(palette.successText)
                    .accessibilityHidden(true)
                Text("Ya estás en la familia")
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                Text("Lo que la familia registró ya está en tu teléfono.")
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)
                if !members.isEmpty {
                    Banner(members)
                }
            case .joinedBefore(let members):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(palette.successText)
                    .accessibilityHidden(true)
                Text("Ya eres parte de la familia")
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                Text("Tu cuenta ya se había unido: la respuesta del primer intento no llegó.")
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)
                if !members.isEmpty {
                    Banner(members)
                }
            case .refused(let title, let message, _):
                Text(title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                Banner(message, tone: .warning)
            }
        } else if model.isUnavailable {
            ContentUnavailableView(
                "Las invitaciones a la familia no están disponibles",
                systemImage: "person.2",
                description: Text("Inténtalo más tarde.")
            )
        } else {
            switch model.state {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, Space.s28)
            case .failed(let error):
                ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorSymbol: error.symbol, emptyTitle: "", emptySymbol: "person.2") {
                    Task { await model.load() }
                }
            case .empty:
                ContentUnavailableView(
                    "Esta invitación ya no sirve",
                    systemImage: "envelope.badge",
                    description: Text("Venció, se canceló o ya se usó. Pide una nueva a quien te invitó.")
                )
            case .loaded(let preview):
                invitation(preview)
            }
        }
    }

    @ViewBuilder
    private func invitation(_ preview: InvitationPreview) -> some View {
        HStack(spacing: -Space.s12) {
            Avatar(name: preview.inviterName)
            Avatar(name: preview.invitedName)
        }
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: Space.s6) {
            Text(model.title)
                .textStyle(.titleMd)
                .foregroundStyle(palette.ink)
            if let question = model.question {
                Text(question)
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)
            }
        }
        if let note = model.nameNote {
            Text(note)
                .textStyle(.body)
                .foregroundStyle(palette.ink)
        }
        if let shared = model.registrationsNote {
            Text(shared)
                .textStyle(.body)
                .foregroundStyle(palette.ink)
        }
        list("Se comparte con la familia", InvitationViewModel.shared, symbol: "checkmark")
        list("Queda solo tuyo", InvitationViewModel.own, symbol: "lock")
        Text([InvitationViewModel.footnote, model.expiry].compactMap { $0 }.joined(separator: " "))
            .textStyle(.caption)
            .foregroundStyle(palette.inkMuted)
        if let problem = model.previewProblem {
            VStack(alignment: .leading, spacing: Space.s10) {
                Banner(problem, tone: .warning)
                Button("Reintentar") { Task { await model.load() } }
                    .buttonStyle(.amistad(.tint, height: .medium))
            }
        }
        if let problem = model.problem {
            Banner(problem, tone: .warning)
        }
    }

    private func list(_ title: String, _ lines: [String], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            Text(title)
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            ForEach(lines, id: \.self) { line in
                Label {
                    Text(line)
                        .textStyle(.callout)
                        .foregroundStyle(palette.ink)
                } icon: {
                    Image(systemName: symbol)
                        .foregroundStyle(palette.inkMuted)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .amistadCard(padding: Space.s14)
    }

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: Space.s8) {
            switch model.outcome {
            case .joined:
                Button("Ver mis eventos", action: openMyEvents)
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                Button("Ver mi familia", action: openFamily)
                    .buttonStyle(.amistad(.outline, fullWidth: true))
            case .joinedBefore:
                Button("Ver mi familia", action: openFamily)
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                Button("Ver mis eventos", action: openMyEvents)
                    .buttonStyle(.amistad(.outline, fullWidth: true))
            case .refused(_, _, let action):
                switch action {
                case .openFamily:
                    Button("Ver mi familia", action: openFamily)
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                case .openMyEvents:
                    Button("Ver mis eventos", action: openMyEvents)
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                case nil:
                    Button("Cerrar") { dismiss() }
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                }
            case nil:
                if model.state.value != nil, !model.isUnavailable {
                    Button {
                        model.requestAccept()
                    } label: {
                        if model.isAccepting || model.isWaitingForPreview {
                            ProgressView()
                        } else {
                            Text("Sí, soy yo. Unirme")
                        }
                    }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                    .disabled(!model.canAccept)
                    Button("No soy yo") { dismiss() }
                        .buttonStyle(.amistad(.outline, height: .medium))
                }
            }
        }
        .padding(.horizontal, Space.s20)
        .padding(.vertical, Space.s12)
        .background(palette.bg)
    }
}

#Preview("¿Eres tú?") {
    NavigationStack {
        InvitationScreen(model: .preview(), openFamily: {}, openMyEvents: {})
    }
    .amistadTheme(.amistad)
}

#Preview("Ya no sirve") {
    NavigationStack {
        InvitationScreen(model: .preview(.empty), openFamily: {}, openMyEvents: {})
    }
    .amistadTheme(.amistad)
}
