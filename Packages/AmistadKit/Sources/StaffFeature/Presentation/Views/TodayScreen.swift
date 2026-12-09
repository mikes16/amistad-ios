import AmistadCore
import AmistadDesign
import SwiftUI

/// «Hoy»: los eventos de hoy donde tengo permiso, con qué puedo hacer en cada uno. Tocar uno lo abre (`open`).
///
/// Vuelve a cargar al aparecer, al volver al frente, al jalar y cuando cambia la fecha de la iglesia.
public struct TodayScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: TodayViewModel
    private let open: (String) -> Void

    public init(model: TodayViewModel, open: @escaping (String) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                Text(model.today)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(model.greeting)
                    .textStyle(.titleLg)
                    .foregroundStyle(palette.ink)
                if let clock = model.clockNotice {
                    Banner(clock, tone: .warning)
                }
                if model.isOffline {
                    Banner("Sin conexión: tus eventos de hoy según tus permisos guardados, sin horarios.", tone: .warning)
                }
                if model.offersNotifications {
                    Button("Activar notificaciones") {
                        Task { await model.requestNotifications() }
                    }
                    .buttonStyle(.amistad(.inverse, fullWidth: true))
                }
                content
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Hoy")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh() }
        .task(id: model.reloadKey) { await model.load() }
        // Con la app abierta después de medianoche: «Hoy» es el día nuevo.
        .task { await model.keepCurrent() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.load() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 160)
        case .failed(let error):
            ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorSymbol: error.symbol, emptyTitle: "", emptySymbol: "calendar") {
                Task { await model.load() }
            }
        case .empty:
            Banner("Hoy no tienes eventos. En Eventos están los demás donde tienes permiso.")
        case .loaded:
            Text("Hoy sirves en")
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            ForEach(model.rows) { row in
                Button {
                    open(row.id)
                } label: {
                    VStack(alignment: .leading, spacing: Space.s6) {
                        Text(row.title)
                            .textStyle(.heading)
                            .foregroundStyle(palette.ink)
                        if let when = row.when {
                            Text(when)
                                .textStyle(.callout)
                                .foregroundStyle(palette.inkMuted)
                        }
                        HStack(spacing: Space.s8) {
                            if row.isCancelled {
                                StatusTag("Cancelado", tone: .warning)
                            }
                            if !row.permissions.isEmpty {
                                StatusTag(row.permissions, tone: .brand)
                            }
                            Spacer(minLength: 0)
                            RowChevron()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .amistadCard()
                }
                .buttonStyle(.plain)
            }
        }
    }
}

#Preview {
    NavigationStack {
        TodayScreen(model: .preview(), open: { _ in })
    }
    .amistadTheme(.servidores, dark: true)
}
