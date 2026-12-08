import AmistadCore
import AmistadDesign
import SwiftUI

/// Un registro de la lista, solo para ver: el pago, cada persona (activa o no) con su pase, sus entradas y lo que se
/// le entregó. Marcar su entrada a mano se hace desde «Escanear» («Buscar por nombre»), con el turno elegido.
public struct RosterEntryScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: RosterEntryViewModel

    public init(model: RosterEntryViewModel) {
        _model = State(initialValue: model)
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
    }
}

#Preview {
    NavigationStack {
        RosterEntryScreen(model: .preview())
    }
    .amistadTheme(.servidores, dark: true)
}
