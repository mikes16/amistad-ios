import AmistadCore
import AmistadDesign
import SwiftUI

/// El historial del turno: lo que marcó este teléfono, lo más nuevo arriba, con su estado y cuántas faltan por subir.
/// Lo que el servidor corrigió (ya había entrado, otro teléfono, el reloj) y lo rechazado, con su motivo.
public struct ScanHistoryScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: ScanHistoryViewModel
    @State private var isConfirmingDiscard = false
    @State private var isConfirmingDiscardAside = false

    public init(model: ScanHistoryViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        List {
            Section {
                HStack {
                    StatusTag(
                        model.pendingCount == 0 ? (model.setAsideNotice == nil ? "Todo subido" : "Sin leer") : "\(model.pendingCount) sin subir",
                        tone: model.pendingCount == 0 && model.setAsideNotice == nil ? .success : .warning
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
                if let aside = model.setAsideNotice {
                    Banner(aside, tone: .warning)
                }
                if model.setAsideCount > 0 {
                    Button("Descartar lo que no se pudo leer", role: .destructive) {
                        isConfirmingDiscardAside = true
                    }
                    .buttonStyle(.amistad(.outline, height: .small))
                }
                if model.heldCount > 0 {
                    Button(model.heldCount == 1 ? "Descartar la retenida" : "Descartar las \(model.heldCount) retenidas", role: .destructive) {
                        isConfirmingDiscard = true
                    }
                    .buttonStyle(.amistad(.outline, height: .small))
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
        .confirmationDialog("¿Descartar sin subir?", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) {
                Task { await model.discardHeld() }
            }
        } message: {
            Text(model.discardQuestion ?? "")
        }
        .confirmationDialog("¿Descartar sin subir?", isPresented: $isConfirmingDiscardAside, titleVisibility: .visible) {
            Button("Descartar", role: .destructive) {
                Task { await model.discardSetAside() }
            }
        } message: {
            Text(model.discardSetAsideQuestion ?? "")
        }
        .task(id: model.reloadKey) { await model.load() }
    }

    private func tag(_ state: ScanHistoryViewModel.Row.State) -> String {
        switch state {
        case .pending: "Pendiente"
        case .uploaded: "Subida"
        case .warning: "Aviso"
        case .corrected: "Corregida"
        case .held: "Retenida"
        }
    }

    private func tone(_ state: ScanHistoryViewModel.Row.State) -> StatusTag.Tone {
        switch state {
        case .pending, .warning, .held: .warning
        case .uploaded: .success
        case .corrected: .accent
        }
    }
}

#Preview {
    NavigationStack {
        ScanHistoryScreen(model: .preview())
    }
    .amistadTheme(.servidores, dark: true)
}
