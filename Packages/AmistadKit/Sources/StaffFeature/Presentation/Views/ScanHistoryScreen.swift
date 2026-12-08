import AmistadCore
import AmistadDesign
import SwiftUI

/// El historial del turno: lo que marcó este teléfono, lo más nuevo arriba, con su estado y cuántas faltan por subir.
/// Lo que el servidor corrigió (ya había entrado, otro teléfono, el reloj) y lo rechazado, con su motivo.
public struct ScanHistoryScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: ScanHistoryViewModel

    public init(model: ScanHistoryViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        List {
            Section {
                HStack {
                    StatusTag(
                        model.pendingCount == 0 ? "Todo subido" : "\(model.pendingCount) sin subir",
                        tone: model.pendingCount == 0 ? .success : .warning
                    )
                    Spacer()
                    if model.pendingCount > 0 {
                        Button {
                            Task { await model.upload() }
                        } label: {
                            if model.isUploading { ProgressView() } else { Text("Subir ahora") }
                        }
                        .buttonStyle(.amistad(.outline, height: .small))
                        .disabled(model.isUploading)
                    }
                }
                if let problem = model.uploadProblem {
                    Banner(problem, tone: .warning)
                }
            }
            .listRowBackground(palette.bg)
            Section("Este turno, en este teléfono") {
                if model.visibleRows.isEmpty {
                    Text("Todavía no hay entradas marcadas en este teléfono.")
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                }
                ForEach(model.visibleRows) { row in
                    VStack(alignment: .leading, spacing: Space.s4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.title)
                                .textStyle(.bodyStrong)
                                .foregroundStyle(palette.ink)
                            Spacer()
                            StatusTag(tag(row.state), tone: tone(row.state))
                        }
                        Text(row.subtitle)
                            .textStyle(.caption)
                            .foregroundStyle(palette.inkMuted)
                        if row.state != .pending, row.state != .uploaded {
                            Text(row.detail)
                                .textStyle(.callout)
                                .foregroundStyle(row.state == .warning ? palette.ink : palette.warningText)
                        }
                    }
                    .padding(.vertical, Space.s6)
                    .listRowBackground(palette.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .navigationTitle("Historial")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.upload() }
        .task(id: model.reloadKey) { await model.load() }
    }

    private func tag(_ state: ScanHistoryViewModel.Row.State) -> String {
        switch state {
        case .pending: "Pendiente"
        case .uploaded: "Subida"
        case .warning: "Aviso"
        case .corrected: "Corregida"
        case .refused: "No se subió"
        }
    }

    private func tone(_ state: ScanHistoryViewModel.Row.State) -> StatusTag.Tone {
        switch state {
        case .pending, .warning: .warning
        case .uploaded: .success
        case .corrected, .refused: .accent
        }
    }
}

#Preview {
    NavigationStack {
        ScanHistoryScreen(model: .preview())
    }
    .amistadTheme(.servidores, dark: true)
}
