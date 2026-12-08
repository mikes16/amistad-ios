import AmistadCore
import AmistadDesign
import SwiftUI

/// Un registro de la lista: el pago, cada persona (activa o no) con su pase, sus entradas y lo que se le entregó. Si le
/// falta pagar y tengo Taquilla, «Cobrar $250» (`collect`). Marcar su entrada a mano se hace desde «Escanear» («Buscar
/// por nombre»), con el turno elegido.
public struct RosterEntryScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: RosterEntryViewModel
    private let collect: (RosterRegistration) -> Void
    private let refreshKey: String

    /// - Parameters:
    ///   - collect: cobrarle lo que falta.
    ///   - refreshKey: cambia cuando cambia la lista guardada: el registro se vuelve a leer.
    public init(model: RosterEntryViewModel, refreshKey: String = "", collect: @escaping (RosterRegistration) -> Void = { _ in }) {
        _model = State(initialValue: model)
        self.collect = collect
        self.refreshKey = refreshKey
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                Text(model.session)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(model.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if let status = model.status {
                    Banner(status, tone: .warning)
                }
                HStack(spacing: Space.s8) {
                    StatusTag(model.payment, tone: model.paymentNeedsAttention ? .warning : .success)
                    ForEach(Array(model.registrationTickets.enumerated()), id: \.offset) { _, ticket in
                        StatusTag(ticket)
                    }
                }
                if let cents = model.collectCents {
                    Button("Cobrar \(Fmt.money(cents))") { collect(model.registration) }
                        .buttonStyle(.amistad(.success, fullWidth: true))
                }
                if let phone = model.phone {
                    Text(phone)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                VStack(spacing: 0) {
                    ForEach(model.people) { person in
                        VStack(alignment: .leading, spacing: Space.s4) {
                            ListRow(title: person.name, subtitle: person.isActive ? person.pass : "Ya no va") {
                                Avatar(name: person.name)
                            } trailing: {
                                EmptyView()
                            }
                            ForEach(Array((person.checkins + person.credentials).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .textStyle(.caption)
                                    .foregroundStyle(palette.inkMuted)
                                    .padding(.leading, Size.avatar + Space.s12)
                            }
                        }
                        .opacity(person.isActive ? 1 : 0.6)
                        .padding(.vertical, Space.s6)
                    }
                }
                .amistadCard(padding: Space.s14)
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Registro")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: refreshKey) { await model.refresh() }
    }
}

#Preview {
    NavigationStack {
        RosterEntryScreen(model: .preview())
    }
    .amistadTheme(.servidores, dark: true)
}
