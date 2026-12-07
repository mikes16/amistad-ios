import AmistadCore
import AmistadDesign
import SwiftUI

/// Registrarse a un evento, en una hoja con su propia pila: la función, quiénes van, el resumen y listo.
public struct RegistrationFlowScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: RegistrationFlowViewModel
    private let openRegistration: (MyRegistration.ID) -> Void
    private let addPerson: (() -> Void)?

    /// - Parameters:
    ///   - openRegistration: «Ver mi registro»: la app cierra la hoja y abre el registro.
    ///   - addPerson: «Agregar a otra persona» a la familia. Sin él, no se ofrece.
    public init(
        model: RegistrationFlowViewModel,
        openRegistration: @escaping (MyRegistration.ID) -> Void,
        addPerson: (() -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.openRegistration = openRegistration
        self.addPerson = addPerson
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s14) {
                    if model.sessionChanged {
                        Banner("Tu sesión cambió. Cierra y vuelve a intentarlo.", tone: .warning)
                    }
                    Text(model.eventTitle)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                    step
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s20)
            }
            .background(palette.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if model.canGoBack {
                        Button {
                            model.back()
                        } label: {
                            Label("Atrás", systemImage: "chevron.left")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.step != .done {
                        Button("Cancelar") { dismiss() }
                            .disabled(model.isConfirming)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomAction
                    .padding(.horizontal, Space.s20)
                    .padding(.vertical, Space.s12)
                    .background(palette.bg)
            }
            .task { await model.loadFamily() }
            .interactiveDismissDisabled(model.isConfirming)
        }
    }

    private var title: String {
        switch model.step {
        case .session: return "Elige la función"
        case .people: return "¿Quién va?"
        case .summary: return "Resumen"
        case .done: return "¡Listo!"
        }
    }

    @ViewBuilder
    private var step: some View {
        switch model.step {
        case .session: sessionStep
        case .people: peopleStep
        case .summary: summaryStep
        case .done: doneStep
        }
    }

    // MARK: - Pasos

    @ViewBuilder
    private var sessionStep: some View {
        if let text = model.noSessionsText {
            Banner(text, tone: .info)
        } else {
            sessionList
        }
    }

    private var sessionList: some View {
        VStack(spacing: 0) {
            ForEach(model.sessions) { option in
                Button {
                    model.selectSession(option.id)
                } label: {
                    ListRow(title: option.title, subtitle: option.subtitle) {
                        SelectionMark(isSelected: model.sessionId == option.id)
                    } trailing: {
                        if let tag = option.tag {
                            StatusTag(tag, tone: option.isAvailable ? .warning : .neutral)
                        }
                    }
                    .padding(.vertical, Space.s6)
                }
                .buttonStyle(.plain)
                .disabled(!option.isAvailable)
                .accessibilityAddTraits(model.sessionId == option.id ? .isSelected : [])
            }
        }
        .amistadCard(padding: Space.s14)
    }

    @ViewBuilder
    private var peopleStep: some View {
        switch model.family {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, Space.s28)
        case .failed(let error):
            ListStatus(isLoading: false, errorMessage: error.message, emptyTitle: "", emptySymbol: "person.2") {
                Task { await model.loadFamily() }
            }
        case .empty:
            ContentUnavailableView(
                "Tu cuenta todavía no tiene familia",
                systemImage: "person.2",
                description: Text("Para registrar a alguien desde la app, tu cuenta necesita su familia. Pide ayuda en la iglesia.")
            )
        case .loaded:
            VStack(alignment: .leading, spacing: Space.s10) {
                if let text = model.everyoneHasPlaceText {
                    // Nadie más que elegir: se dice en lugar de una lista apagada.
                    Banner(text, tone: .info)
                } else {
                    if let note = model.peopleNote {
                        Text(note)
                            .textStyle(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                    peopleList
                }
                problemBanner
            }
        }
    }

    private var peopleList: some View {
        VStack(spacing: 0) {
            ForEach(model.people) { person in
                Button {
                    model.toggle(person.id)
                } label: {
                    ListRow(title: person.name, subtitle: person.detail) {
                        SelectionMark(isSelected: person.isSelected)
                    } trailing: {
                        EmptyView()
                    }
                    .padding(.vertical, Space.s6)
                    .opacity(person.hasPlace ? 0.5 : 1)
                }
                .buttonStyle(.plain)
                .disabled(!person.isSelectable)
                .accessibilityAddTraits(person.isSelected ? .isSelected : [])
            }
            if let addPerson {
                Button(action: addPerson) {
                    ListRow(title: "Agregar a otra persona") {
                        Image(systemName: "plus.circle")
                            .foregroundStyle(palette.brandText)
                    } trailing: {
                        EmptyView()
                    }
                    .padding(.vertical, Space.s6)
                }
                .buttonStyle(.plain)
            }
        }
        .amistadCard(padding: Space.s14)
    }

    @ViewBuilder
    private var summaryStep: some View {
        switch model.quote {
        case .loading, .empty:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, Space.s28)
        case .failed(let error):
            ListStatus(isLoading: false, errorMessage: error.message, emptyTitle: "", emptySymbol: "ticket") {
                Task { await model.loadQuote() }
            }
        case .loaded(let quote):
            VStack(alignment: .leading, spacing: Space.s14) {
                VStack(spacing: 0) {
                    ForEach(quote.lines) { line in
                        ListRow(title: line.name, subtitle: line.detail) {
                            Avatar(name: line.name)
                        } trailing: {
                            Text(line.amount)
                                .textStyle(.body)
                                .foregroundStyle(palette.ink)
                        }
                        .padding(.vertical, Space.s6)
                    }
                    if let total = quote.total {
                        palette.border.frame(height: 1).padding(.vertical, Space.s6)
                        HStack {
                            Text("Total")
                                .textStyle(.bodyStrong)
                            Spacer()
                            Text(total)
                                .textStyle(.bodyStrong)
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.vertical, Space.s6)
                    }
                }
                .amistadCard(padding: Space.s14)

                if let places = quote.places {
                    Text(places)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }

                if !quote.options.isEmpty {
                    SectionHeader("Cómo pagar")
                    VStack(spacing: 0) {
                        ForEach(quote.options) { option in
                            Button {
                                model.selectPayment(option.payment)
                            } label: {
                                ListRow(title: option.title, subtitle: option.detail) {
                                    SelectionMark(isSelected: model.payment == option.payment)
                                } trailing: {
                                    EmptyView()
                                }
                                .padding(.vertical, Space.s6)
                            }
                            .buttonStyle(.plain)
                            .disabled(!option.isAvailable)
                            .accessibilityAddTraits(model.payment == option.payment ? .isSelected : [])
                        }
                    }
                    .amistadCard(padding: Space.s14)
                }

                if let notice = quote.notice {
                    Banner(notice, tone: .info)
                }
                problemBanner
            }
        }
    }

    @ViewBuilder
    private var doneStep: some View {
        if let result = model.result {
            VStack(alignment: .leading, spacing: Space.s14) {
                Label {
                    Text(result.message)
                        .textStyle(.bodyStrong)
                        .foregroundStyle(palette.ink)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(palette.success)
                }
                VStack(spacing: 0) {
                    ForEach(result.people, id: \.self) { name in
                        ListRow(title: name) {
                            Avatar(name: name)
                        } trailing: {
                            EmptyView()
                        }
                        .padding(.vertical, Space.s6)
                    }
                    palette.border.frame(height: 1).padding(.vertical, Space.s6)
                    HStack {
                        Text("Total")
                            .textStyle(.bodyStrong)
                        Spacer()
                        Text(result.total)
                            .textStyle(.bodyStrong)
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.vertical, Space.s6)
                }
                .amistadCard(padding: Space.s14)
                Button("Ver mi registro") { openRegistration(result.registrationId) }
                    .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
            }
        }
    }

    @ViewBuilder
    private var problemBanner: some View {
        if let problem = model.problem {
            VStack(alignment: .leading, spacing: Space.s8) {
                Banner(problem.message, tone: .warning)
                ForEach(problem.actions, id: \.self) { action in
                    switch action {
                    case .openRegistration(let id):
                        Button("Ver mi registro") { openRegistration(id) }
                            .buttonStyle(.amistad(.outline, height: .medium))
                    case .changePeople:
                        Button("Cambiar personas") { model.changePeople() }
                            .buttonStyle(.amistad(.outline, height: .medium))
                    }
                }
            }
        }
    }

    // MARK: - La acción de abajo

    @ViewBuilder
    private var bottomAction: some View {
        switch model.step {
        case .session:
            Button("Continuar") { model.continueFromSession() }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(!model.canContinueFromSession)
        case .people:
            Button("Continuar") {
                Task { await model.continueFromPeople() }
            }
            .buttonStyle(.amistad(.primary, fullWidth: true))
            .disabled(!model.canContinueFromPeople || model.sessionChanged)
        case .summary:
            Button {
                Task { await model.confirm() }
            } label: {
                if model.isConfirming {
                    ProgressView()
                } else {
                    Text(model.confirmTitle)
                }
            }
            .buttonStyle(.amistad(.primary, fullWidth: true))
            .disabled(!model.canConfirm)
        case .done:
            Button("Listo") { dismiss() }
                .buttonStyle(.amistad(.primary, fullWidth: true))
        }
    }
}

/// La marca de una fila que se elige: círculo vacío o con palomita.
private struct SelectionMark: View {
    @Environment(\.palette) private var palette
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(isSelected ? palette.brand : palette.borderStrong)
            .accessibilityHidden(true)
    }
}

#Preview("Congreso") {
    RegistrationFlowScreen(model: .preview(), openRegistration: { _ in }, addPerson: {})
}

#Preview("Funciones gratis") {
    RegistrationFlowScreen(model: .preview(.play, pricing: .free), openRegistration: { _ in })
}

#Preview("Solo con tarjeta") {
    RegistrationFlowScreen(model: .preview(pricing: .cardOnly), openRegistration: { _ in })
}

#Preview("Sin familia") {
    RegistrationFlowScreen(model: .preview(scenario: .empty), openRegistration: { _ in })
}
