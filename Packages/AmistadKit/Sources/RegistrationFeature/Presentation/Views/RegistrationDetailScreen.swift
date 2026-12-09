import AmistadCore
import AmistadDesign
import SwiftUI

/// Un registro: estado, personas, pagos, las reglas con que se hizo y sus boletos. Desde aquí se cancela,
/// con los diálogos del sistema.
public struct RegistrationDetailScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: RegistrationDetailViewModel
    private let openTickets: (MyRegistration) -> Void

    /// - Parameter openTickets: «Ver boletos».
    public init(model: RegistrationDetailViewModel, openTickets: @escaping (MyRegistration) -> Void) {
        _model = State(initialValue: model)
        self.openTickets = openTickets
    }

    public var body: some View {
        content
            .background(palette.bg)
            .navigationTitle(model.state.value?.title ?? model.initialTitle ?? "Mi registro")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: model.reloadKey) { await model.load() }
            // Mientras se confirma un pago que la hoja ya terminó, el registro se actualiza solo.
            .task(id: model.isConfirmingPayment) {
                if model.isConfirmingPayment { await model.watchConfirmation() }
            }
            .confirmationDialog(
                "¿Cancelar tu registro?",
                isPresented: Binding(
                    get: { if case .confirmCancellation = model.dialog { return true } else { return false } },
                    set: { if !$0, case .confirmCancellation = model.dialog { model.dialog = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Cancelar registro", role: .destructive) {
                    model.dialog = nil
                    Task { await model.confirmCancellation() }
                }
                Button("No cancelar", role: .cancel) { model.dialog = nil }
            } message: {
                if case .confirmCancellation(let message) = model.dialog {
                    Text(message)
                }
            }
            .alert(
                noticeTitle,
                isPresented: Binding(
                    get: { if case .notice = model.dialog { return true } else { return false } },
                    set: { if !$0, case .notice = model.dialog { model.dialog = nil } }
                )
            ) {
                Button("Entendido", role: .cancel) { model.dialog = nil }
            } message: {
                if case .notice(_, let message) = model.dialog {
                    Text(message)
                }
            }
    }

    private var noticeTitle: String {
        if case .notice(let title, _) = model.dialog { return title }
        return ""
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading, .empty:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorSymbol: error.symbol, emptyTitle: "", emptySymbol: "ticket") {
                Task { await model.load() }
            }
        case .loaded(let registration):
            ScrollView {
                page(registration)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.s20)
            }
            .refreshable { await model.load() }
        }
    }

    private func page(_ registration: RegistrationContent) -> some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            VStack(alignment: .leading, spacing: Space.s6) {
                if let date = registration.date {
                    Text(date)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                }
                Text(registration.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if let badge = registration.badge {
                    StatusTag(badge.text, tone: badge.tone.statusTone)
                }
            }

            if let note = registration.statusNote {
                Banner(note, tone: .info)
            }

            if model.isConfirmingPayment {
                Banner("Estamos confirmando tu pago. Esta pantalla se actualiza sola.", tone: .info)
            } else if registration.holdExpiresAt != nil {
                // Cada segundo, como el botón de pagar: los dos cambian juntos cuando vence.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let hold = registration.holdText(at: context.date) {
                        Banner(hold, tone: .warning)
                    }
                }
            }

            if let payBy = registration.payBy {
                Banner(payBy, tone: .warning)
            }

            SectionHeader("Personas")
            VStack(spacing: 0) {
                ForEach(registration.people) { person in
                    ListRow(title: person.name, subtitle: person.isInactive ? "Ya no ocupa lugar" : nil) {
                        Avatar(name: person.name)
                    } trailing: {
                        Text(person.amount)
                            .textStyle(.body)
                            .foregroundStyle(palette.ink)
                    }
                    .padding(.vertical, Space.s6)
                    .opacity(person.isInactive ? 0.6 : 1)
                }
            }
            .amistadCard(padding: Space.s14)

            SectionHeader("Pago")
            VStack(alignment: .leading, spacing: Space.s8) {
                line("Total", registration.total, strong: true)
                if let paid = registration.paid {
                    line("Pagado", paid)
                }
                if let balance = registration.balance {
                    line("Por pagar", balance)
                }
                if let method = registration.paymentMethod {
                    line("Forma de pago", method)
                }
            }
            .amistadCard(padding: Space.s14)

            if !registration.terms.isEmpty {
                SectionHeader("Condiciones")
                VStack(alignment: .leading, spacing: Space.s8) {
                    ForEach(registration.terms, id: \.self) { term in
                        Text(term)
                            .textStyle(.callout)
                            .foregroundStyle(palette.ink)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .amistadCard(padding: Space.s14)
            }

            // El botón sigue al reloj: cuando vence el apartado (o el plazo), desaparece.
            if registration.balance != nil {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let payTitle = model.payTitle(at: context.date) {
                        VStack(alignment: .leading, spacing: Space.s14) {
                            Button {
                                Task { await model.payByCard() }
                            } label: {
                                if model.isPaying {
                                    ProgressView()
                                } else {
                                    Text(payTitle)
                                }
                            }
                            .buttonStyle(.amistad(.primary, fullWidth: true))
                            .disabled(model.isPaying)
                            Label("Amistad no guarda los datos de tu tarjeta.", systemImage: "lock")
                                .textStyle(.caption)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                }
            }

            if registration.ticketCount > 0 {
                Button(registration.ticketCount == 1 ? "Ver boleto" : "Ver boletos") {
                    openTickets(registration.registration)
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
            }

            if registration.canCancel {
                Button("Cancelar registro", role: .destructive) {
                    Task { await model.requestCancellation() }
                }
                .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                .disabled(model.isCancelling)
            }
        }
    }

    private func line(_ title: String, _ value: String, strong: Bool = false) -> some View {
        HStack {
            Text(title)
                .textStyle(strong ? .bodyStrong : .body)
                .foregroundStyle(palette.inkMuted)
            Spacer()
            Text(value)
                .textStyle(strong ? .bodyStrong : .body)
                .foregroundStyle(palette.ink)
        }
    }
}

#Preview("Confirmado") {
    NavigationStack {
        RegistrationDetailScreen(model: .preview(), openTickets: { _ in })
    }
}

#Preview("Apartado") {
    NavigationStack {
        RegistrationDetailScreen(model: .preview(MyRegistration.samples[1]), openTickets: { _ in })
    }
}

#Preview("Sin conexión") {
    NavigationStack {
        RegistrationDetailScreen(model: .preview(scenario: .offline), openTickets: { _ in })
    }
}
