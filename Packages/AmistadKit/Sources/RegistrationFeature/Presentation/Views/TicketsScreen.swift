import AmistadCore
import AmistadDesign
import SwiftUI

/// Mis boletos (o los de un registro), por evento. Cada uno lleva al boleto a pantalla completa. Abre sin señal:
/// lo guardado en el teléfono se ve con la fecha en que se guardó.
public struct TicketsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: TicketsViewModel
    private let open: (Ticket) -> Void

    /// - Parameter open: se tocó un boleto: lleva a verlo a pantalla completa.
    public init(model: TicketsViewModel, open: @escaping (Ticket) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s14) {
                if let note = model.savedNote {
                    Banner(note, tone: .warning)
                }
                if let groups = model.state.value {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: Space.s8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                    .textStyle(.bodyStrong)
                                    .foregroundStyle(palette.ink)
                                if let date = group.date {
                                    Text(date)
                                        .textStyle(.caption)
                                        .foregroundStyle(palette.inkMuted)
                                }
                            }
                            ForEach(group.tickets) { row in
                                Button {
                                    open(row.ticket)
                                } label: {
                                    ListRow(title: row.title, subtitle: row.detail) {
                                        Image(systemName: row.ticket.kind == .pass ? "person.text.rectangle" : "ticket")
                                            .foregroundStyle(palette.brandText)
                                            .frame(width: 32)
                                    } trailing: {
                                        RowChevron()
                                    }
                                    .amistadCard(padding: Space.s14)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorSymbol: model.state.error?.symbol,
                        emptyTitle: "No tienes boletos de eventos próximos",
                        emptySymbol: "ticket"
                    ) {
                        Task { await model.load() }
                    }
                }
            }
            .padding(Space.s20)
        }
        .background(palette.bg)
        .navigationTitle(model.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        // Vuelve a cargar al entrar o salir y cuando cambian mis registros (también al guardar un pase).
        .task(id: model.reloadKey) { await model.load() }
        .refreshable { await model.load() }
    }
}

#Preview("Mis boletos") {
    NavigationStack {
        TicketsScreen(model: .preview(), open: { _ in })
    }
}

#Preview("Sin conexión") {
    NavigationStack {
        TicketsScreen(model: .preview(.offline), open: { _ in })
    }
}
