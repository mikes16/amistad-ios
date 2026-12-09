import AmistadCore
import AmistadDesign
import SwiftUI

/// «Eventos»: todos los eventos donde tengo permiso, para abrir uno de otro día y bajar su lista con anticipación.
public struct StaffEventsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: StaffEventsViewModel
    private let open: (String) -> Void

    public init(model: StaffEventsViewModel, open: @escaping (String) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s12) {
                if model.rows.isEmpty {
                    Banner("Todavía no tienes permisos en ningún evento.")
                } else {
                    Text("Descarga la lista antes de llegar: así buscas a la gente aunque no haya señal.")
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                    VStack(spacing: 0) {
                        ForEach(model.rows) { row in
                            Button {
                                open(row.id)
                            } label: {
                                ListRow(title: row.title, subtitle: "\(row.dates)\n\(row.permissions)") {
                                    Image(systemName: row.hasEnded ? "calendar.badge.checkmark" : "calendar")
                                        .foregroundStyle(palette.inkMuted)
                                        .frame(width: Size.avatar)
                                } trailing: {
                                    if row.isCancelled {
                                        StatusTag("Cancelado", tone: .warning)
                                    } else if row.hasEnded {
                                        StatusTag("Terminó")
                                    } else {
                                        RowChevron()
                                    }
                                }
                                .padding(.vertical, Space.s6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .amistadCard(padding: Space.s14)
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Eventos")
        .refreshable { await model.refresh() }
    }
}

#Preview {
    NavigationStack {
        StaffEventsScreen(model: .preview(), open: { _ in })
    }
    .amistadTheme(.servidores, dark: true)
}
