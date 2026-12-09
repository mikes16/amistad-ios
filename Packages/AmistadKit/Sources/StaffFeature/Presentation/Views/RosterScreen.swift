import AmistadCore
import AmistadDesign
import SwiftUI

/// La lista de un evento, con buscar: local e inmediato sobre lo guardado; sin resultados y con red, «Buscar en el
/// servidor». Tocar un registro lo abre (`open`). Dice de cuándo es la lista y si es vieja; se pone al día cuando
/// otra pantalla la sincroniza y se sincroniza al volver al frente y cada cierto tiempo a la vista.
public struct RosterScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: RosterViewModel
    private let open: (RosterRegistration) -> Void

    public init(model: RosterViewModel, open: @escaping (RosterRegistration) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        List {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: Space.s6) {
                    if let age = model.rosterAge(at: context.date) {
                        Text(age)
                            .textStyle(.caption)
                            .foregroundStyle(palette.inkMuted)
                    } else if model.canCheckIn {
                        Text("Todavía no hay lista guardada en este teléfono. Descárgala desde el evento.")
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                    if let notice = model.rosterNotice(at: context.date) {
                        Banner(notice.text, tone: notice.isWarning ? .warning : .info)
                    }
                }
            }
            if let problem = model.queryProblem {
                Text(problem)
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
            Section {
                ForEach(model.rows) { row in
                    rowView(row)
                }
            }
            if model.canSearchServer {
                Section {
                    Button("Buscar en el servidor") {
                        Task { await model.searchServer() }
                    }
                }
            }
            if model.isSearchingServer {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
            if let problem = model.serverProblem {
                Banner(problem, tone: .warning)
            }
            if let rows = model.serverRows {
                Section("En el servidor") {
                    if rows.isEmpty {
                        Text(model.canCheckIn ? "Tampoco hay nadie con ese nombre o celular." : "No hay nadie con ese nombre o celular.")
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                    ForEach(rows) { row in
                        rowView(row)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $model.query, prompt: "Nombre o últimos 4 del celular")
        .refreshable { await model.refresh() }
        // Al aparecer, con mis permisos nuevos y cuando otra pantalla guardó o borró la lista.
        .task(id: model.reloadKey) { await model.load() }
        .task { await model.keepSynced() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.refresh() }
            }
        }
    }

    private func rowView(_ row: RosterViewModel.Row) -> some View {
        Button {
            if let registration = model.registration(row.id) {
                open(registration)
            }
        } label: {
            ListRow(title: row.name, subtitle: [row.people, row.status].compactMap { $0 }.joined(separator: " · ")) {
                Avatar(name: row.name)
            } trailing: {
                StatusTag(row.payment, tone: row.needsAttention ? .warning : .neutral)
            }
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    NavigationStack {
        RosterScreen(model: .preview(), open: { _ in })
    }
    .amistadTheme(.servidores, dark: true)
}
