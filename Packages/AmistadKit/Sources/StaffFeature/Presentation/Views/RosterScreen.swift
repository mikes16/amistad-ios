import AmistadCore
import AmistadDesign
import SwiftUI

/// La lista de un evento, con buscar: local e inmediato sobre lo guardado; sin resultados y con red, «Buscar en el
/// servidor». Tocar un registro lo abre (`open`).
public struct RosterScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: RosterViewModel
    private let open: (RosterRegistration) -> Void

    public init(model: RosterViewModel, open: @escaping (RosterRegistration) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        List {
            if model.roster == nil {
                Text("Todavía no hay lista guardada en este teléfono. Descárgala desde el evento.")
                    .textStyle(.callout)
                    .foregroundStyle(palette.inkMuted)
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
                        Text("Tampoco hay nadie con ese nombre o celular.")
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
        .task { await model.load() }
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
