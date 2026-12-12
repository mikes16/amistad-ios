import AmistadCore
import AmistadDesign
import SwiftUI

/// «Mis eventos»: mis registros y los de mi familia, próximos o anteriores, y mis lugares en listas de espera.
/// Cada registro lleva a su detalle; cada lugar en una lista, al evento.
public struct MyEventsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: MyEventsViewModel
    private let open: (MyRegistration) -> Void
    private let openEvent: (String) -> Void
    private let openTickets: (() -> Void)?

    /// - Parameters:
    ///   - open: se tocó un registro: lleva a su detalle.
    ///   - openEvent: se tocó un lugar en una lista de espera: lleva al evento.
    ///   - openTickets: «Mis boletos», si la app lo ofrece.
    public init(
        model: MyEventsViewModel,
        open: @escaping (MyRegistration) -> Void,
        openEvent: @escaping (String) -> Void = { _ in },
        openTickets: (() -> Void)? = nil
    ) {
        _model = State(initialValue: model)
        self.open = open
        self.openEvent = openEvent
        self.openTickets = openTickets
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                Picker("Mostrar", selection: $model.scope) {
                    Text("Próximos").tag(RegistrationScope.upcoming)
                    Text("Anteriores").tag(RegistrationScope.past)
                }
                .pickerStyle(.segmented)
                .padding(.bottom, Space.s6)

                ForEach(model.waitlistRows) { row in
                    Button {
                        openEvent(row.entry.eventId)
                    } label: {
                        waitlistRowView(row)
                    }
                    .buttonStyle(.plain)
                }

                if let rows = model.state.value {
                    ForEach(rows) { row in
                        Button {
                            open(row.registration)
                        } label: {
                            rowView(row)
                        }
                        .buttonStyle(.plain)
                    }
                } else if model.state != .empty || model.waitlistRows.isEmpty {
                    // Con lugares en listas de espera y sin registros, no se dice «Aún no tienes registros».
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorIcon: model.state.error?.icon,
                        emptyTitle: model.scope == .upcoming ? "Aún no tienes registros" : "Sin eventos anteriores",
                        emptyIcon: .tickets
                    ) {
                        Task { await model.load() }
                    }
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Mis eventos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let openTickets {
                    Button(action: openTickets) {
                        Label("Mis boletos", icon: .tickets, size: .toolbar)
                    }
                }
            }
        }
        // Vuelve a cargar al entrar o salir, al registrarme o cancelar y al cambiar de lista.
        .task(id: model.reloadKey + [model.scope == .upcoming ? 0 : 1]) { await model.load() }
        .refreshable { await model.load() }
    }

    private func waitlistRowView(_ row: WaitlistRow) -> some View {
        HStack(spacing: Space.s12) {
            if let month = row.month, let day = row.day {
                DateTile(month: month, day: day)
            }
            VStack(alignment: .leading, spacing: Space.s4) {
                Text(row.title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                if let session = row.session {
                    Text(session)
                        .textStyle(.callout)
                        .foregroundStyle(palette.ink)
                }
                // El reloj de un lugar ofrecido avanza mientras se ve.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(row.detail(at: context.date))
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                StatusTag("Lista de espera")
            }
            Spacer(minLength: 0)
            RowChevron()
        }
        .amistadCard()
        .contentShape(Rectangle())
    }

    private func rowView(_ row: MyEventRow) -> some View {
        HStack(spacing: Space.s12) {
            if let month = row.month {
                DateTile(month: month, day: row.day)
            }
            VStack(alignment: .leading, spacing: Space.s4) {
                Text(row.title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                // El reloj de un apartado de tarjeta avanza mientras se ve.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    if let detail = row.detail(at: context.date) {
                        Text(detail)
                            .textStyle(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                if let badge = row.badge {
                    StatusTag(badge.text, tone: badge.tone.statusTone)
                }
            }
            Spacer(minLength: 0)
            RowChevron()
        }
        .amistadCard()
        .contentShape(Rectangle())
    }
}

extension StatusBadge.Tone {
    var statusTone: StatusTag.Tone {
        switch self {
        case .neutral: return .neutral
        case .success: return .success
        case .warning: return .warning
        }
    }
}

#Preview("Mis eventos") {
    NavigationStack {
        MyEventsScreen(model: .preview(), open: { _ in })
    }
}

#Preview("Sin eventos") {
    NavigationStack {
        MyEventsScreen(model: .preview(.empty), open: { _ in })
    }
}

#Preview("Sin conexión") {
    NavigationStack {
        MyEventsScreen(model: .preview(.offline), open: { _ in })
    }
}
