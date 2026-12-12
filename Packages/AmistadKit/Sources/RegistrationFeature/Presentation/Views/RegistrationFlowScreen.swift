import AmistadCore
import AmistadDesign
import SwiftUI

/// Registrarse a un evento, en una hoja con su propia pila: la función, quiénes van, el resumen y listo.
public struct RegistrationFlowScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: RegistrationFlowViewModel
    @State private var confirmsCancel = false
    private let openRegistration: (MyRegistration.ID) -> Void
    private let addPerson: (() -> Void)?
    private let joinWaitlist: ((String?, Int) -> Void)?

    /// - Parameters:
    ///   - openRegistration: «Ver mi registro»: la app cierra la hoja y abre el registro.
    ///   - addPerson: «Agregar a otra persona» a la familia. Sin él, no se ofrece.
    ///   - joinWaitlist: «Anotarme en la lista de espera» (la función y los lugares): la app cierra esta hoja y
    ///     abre la de la lista. Sin él, no se ofrece.
    public init(
        model: RegistrationFlowViewModel,
        openRegistration: @escaping (MyRegistration.ID) -> Void,
        addPerson: (() -> Void)? = nil,
        joinWaitlist: ((String?, Int) -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.openRegistration = openRegistration
        self.addPerson = addPerson
        self.joinWaitlist = joinWaitlist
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
                            Label("Atrás", icon: .chevronLeft, size: .toolbar)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.step == .payment {
                        // El registro ya existe: cerrar no lo cancela, se queda apartado o en «Mis eventos».
                        Button("Cerrar") { dismiss() }
                            .disabled(model.isWorking)
                    } else if model.step != .done {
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
            .interactiveDismissDisabled(model.isConfirming || model.isWorking)
            .confirmationDialog("¿Cancelar tu registro?", isPresented: $confirmsCancel, titleVisibility: .visible) {
                Button("Cancelar registro", role: .destructive) {
                    Task { await model.cancelHold() }
                }
                Button("No cancelar", role: .cancel) {}
            } message: {
                Text("Se liberan los lugares apartados.")
            }
        }
    }

    private var title: String {
        switch model.step {
        case .session: return "Elige la función"
        case .people: return "¿Quién va?"
        case .summary: return "Resumen"
        case .payment: return "Pago"
        case .done: return model.result?.title ?? "¡Listo!"
        }
    }

    @ViewBuilder
    private var step: some View {
        switch model.step {
        case .session: sessionStep
        case .people: peopleStep
        case .summary: summaryStep
        case .payment: paymentStep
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
            ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorIcon: error.icon, emptyTitle: "", emptyIcon: .family) {
                Task { await model.loadFamily() }
            }
        case .empty:
            ContentUnavailableView {
                Label("Tu cuenta todavía no tiene familia", icon: .family, size: .emptyState)
            } description: {
                Text("Para registrar a alguien desde la app, tu cuenta necesita su familia. Pide ayuda en la iglesia.")
            }
        case .loaded:
            VStack(alignment: .leading, spacing: Space.s10) {
                if let added = model.addedMemberProblem {
                    // Se agregó a alguien y la lista no se pudo actualizar: lo elegido se queda.
                    Banner(added, tone: .warning)
                    Button("Reintentar") {
                        Task { await model.retryAddedMember() }
                    }
                    .buttonStyle(.amistad(.outline, height: .medium))
                }
                if let text = model.everyoneHasPlaceText {
                    // Nadie más que elegir: se dice en lugar de una lista apagada. Sí se puede agregar a alguien más.
                    Banner(text, tone: .info)
                    if addPerson != nil {
                        addPersonRow
                            .amistadCard(padding: Space.s14)
                    }
                } else {
                    if let offer = model.offerNote {
                        Banner(offer, tone: .info)
                    }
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
            if addPerson != nil {
                addPersonRow
            }
        }
        .amistadCard(padding: Space.s14)
    }

    /// «Agregar a otra persona» a la familia: la app abre la hoja de Familia y, al volver, la persona nueva queda
    /// elegida si cabe.
    @ViewBuilder
    private var addPersonRow: some View {
        if let addPerson {
            Button(action: addPerson) {
                ListRow(title: "Agregar a otra persona") {
                    // El círculo de `plus.circle` lo pone la fila: un aro del tamaño del símbolo.
                    IconCircle(.add, style: .ring)
                        .foregroundStyle(palette.brandText)
                } trailing: {
                    EmptyView()
                }
                .padding(.vertical, Space.s6)
            }
            .buttonStyle(.plain)
            .disabled(model.sessionChanged)
        }
    }

    @ViewBuilder
    private var summaryStep: some View {
        switch model.quote {
        case .loading, .empty:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, Space.s28)
        case .failed(let error):
            ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorIcon: error.icon, emptyTitle: "", emptyIcon: .tickets) {
                Task { await model.loadQuote() }
            }
        case .loaded(let quote):
            VStack(alignment: .leading, spacing: Space.s14) {
                // El lugar de la lista de espera depende de terminar el pago con tarjeta a tiempo.
                if let note = model.offerPaymentNote {
                    Banner(note, tone: .warning)
                }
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
    private var paymentStep: some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            // El reloj del apartado avanza mientras se ve.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                if let hold = model.holdText(at: context.date) {
                    Label {
                        Text(hold)
                            .textStyle(.bodyStrong)
                            .foregroundStyle(palette.ink)
                    } icon: {
                        IconImage(.clock)
                            .foregroundStyle(palette.brandText)
                    }
                }
            }
            switch model.checkoutState {
            case .paying, nil:
                HStack(spacing: Space.s10) {
                    ProgressView()
                    Text("Abriendo el pago…")
                        .textStyle(.body)
                        .foregroundStyle(palette.inkMuted)
                }
            case .confirming:
                HStack(spacing: Space.s10) {
                    ProgressView()
                    Text("Confirmando tu pago…")
                        .textStyle(.body)
                        .foregroundStyle(palette.inkMuted)
                }
            case .checking:
                // La hoja no terminó el pago: se revisa si el cobro entró antes de decir que no.
                HStack(spacing: Space.s10) {
                    ProgressView()
                    Text("Revisando tu pago…")
                        .textStyle(.body)
                        .foregroundStyle(palette.inkMuted)
                }
            case .notPaid(let message):
                if let message {
                    Banner(message, tone: .warning)
                }
                Text("Tu registro sigue apartado. Paga ahora o cancélalo para liberar los lugares.")
                    .textStyle(.body)
                    .foregroundStyle(palette.ink)
            case .processing:
                Banner("Estamos confirmando tu pago. Tu registro ya está en «Mis eventos» y se actualiza solo.", tone: .info)
            case .ended(let message):
                Banner(message, tone: .warning)
            case .cancelled:
                Banner("Cancelamos tu registro. Los lugares quedaron libres.", tone: .info)
            }
            Label("Amistad no guarda los datos de tu tarjeta.", icon: .lock)
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
        }
    }

    @ViewBuilder
    private var doneStep: some View {
        if let result = model.result {
            VStack(alignment: .leading, spacing: Space.s14) {
                if result.isDone {
                    Label {
                        Text(result.message)
                            .textStyle(.bodyStrong)
                            .foregroundStyle(palette.ink)
                    } icon: {
                        IconImage(.done, filled: true)
                            .foregroundStyle(palette.success)
                    }
                } else {
                    // No quedó lo que se pidió (lista de espera, o un estado que esta versión no conoce): se dice
                    // cómo quedó, sin palomita.
                    Banner(result.message, tone: .warning)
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
                    case .joinWaitlist(let sessionId, let partySize):
                        if let joinWaitlist {
                            Button("Anotarme en la lista de espera") { joinWaitlist(sessionId, partySize) }
                                .buttonStyle(.amistad(.outline, height: .medium))
                        }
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
        case .payment:
            paymentAction
        case .done:
            Button(model.result?.isDone == false ? "Cerrar" : "Listo") { dismiss() }
                .buttonStyle(.amistad(.primary, fullWidth: true))
        }
    }

    @ViewBuilder
    private var paymentAction: some View {
        switch model.checkoutState {
        case .notPaid:
            VStack(spacing: Space.s10) {
                Button(model.payTitle) {
                    Task { await model.payAgain() }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(!model.canPayAgain)
                Button("Cancelar registro", role: .destructive) { confirmsCancel = true }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(!model.canPayAgain)
            }
        case .processing:
            VStack(spacing: Space.s10) {
                if let hold = model.hold {
                    Button("Ver mi registro") { openRegistration(hold.id) }
                        .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
                }
                Button("Listo") { dismiss() }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
            }
        case .ended:
            if model.canStartOver {
                Button("Empezar de nuevo") {
                    Task { await model.startOver() }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
            } else {
                Button("Listo") { dismiss() }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
            }
        case .cancelled:
            Button("Listo") { dismiss() }
                .buttonStyle(.amistad(.primary, fullWidth: true))
        case .paying, .confirming, .checking, nil:
            Button(model.payTitle) {}
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(true)
        }
    }
}

/// La marca de una fila que se elige: círculo vacío o con palomita.
private struct SelectionMark: View {
    @Environment(\.palette) private var palette
    let isSelected: Bool

    var body: some View {
        IconImage(isSelected ? .done : .unselected, filled: isSelected, size: .system(.title3))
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
