import AmistadCore
import AmistadDesign
import SwiftUI

/// Un evento en Servidores: mis permisos y su alcance, cómo es la entrada y, con Entrada, «Escanear boletos»
/// (`openScanner`) y la lista guardada en el teléfono (de cuándo es, si es vieja o si no hay red) con «Ver la lista y
/// buscar» (`openRoster`, con las funciones del evento que se conocen, para nombrar la de cada registro). Sin Entrada,
/// «Pedir permiso de Entrada». Con Taquilla, «Vender en puerta»; con Totales, «Ver totales»; con Coordinación,
/// «Equipo»: cada sección solo con su permiso y con su alcance.
public struct StaffEventScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: StaffEventViewModel
    private let openRoster: ([StaffSession]) -> Void
    private let openScanner: () -> Void
    private let openBoxOffice: ([StaffSession]) -> Void
    private let openTotals: () -> Void
    private let openTeam: () -> Void

    public init(
        model: StaffEventViewModel,
        openRoster: @escaping ([StaffSession]) -> Void,
        openScanner: @escaping () -> Void,
        openBoxOffice: @escaping ([StaffSession]) -> Void = { _ in },
        openTotals: @escaping () -> Void = {},
        openTeam: @escaping () -> Void = {}
    ) {
        _model = State(initialValue: model)
        self.openRoster = openRoster
        self.openScanner = openScanner
        self.openBoxOffice = openBoxOffice
        self.openTotals = openTotals
        self.openTeam = openTeam
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s14) {
                if let dates = model.dates {
                    Text(dates)
                        .overlineStyle()
                        .foregroundStyle(palette.inkMuted)
                }
                Text(model.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if model.isCancelled {
                    Banner("Este evento se canceló: no hay a quién dejar pasar ni cobrar.", tone: .warning)
                }
                // Un cobro en puerta sin confirmar de mi cuenta: aquí se revisa, tenga o no Taquilla.
                if let notice = model.pendingNotice {
                    Banner(notice)
                }
                if let sale = model.resolvedSale {
                    SoldSaleView(sale: sale)
                    Button("Cerrar") { model.closeResolvedSale() }
                        .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                } else if let pending = model.pending {
                    PendingChargeView(
                        state: pending,
                        isSending: model.isCharging,
                        message: model.pendingProblem,
                        review: { Task { await model.reviewPending() } },
                        discard: { Task { await model.discardPending() } },
                        retryRead: { Task { await model.loadPending() } }
                    )
                }
                if model.hasNoPermissions {
                    noPermissions
                } else {
                    permissions
                    if let rules = model.entryRules {
                        Text(rules)
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                    if model.canCheckIn {
                        if model.canScan {
                            Button(action: openScanner) {
                                Label("Escanear boletos", systemImage: "qrcode.viewfinder")
                            }
                            .buttonStyle(.amistad(.primary, fullWidth: true))
                        }
                        rosterCard
                    } else if !model.isCancelled {
                        askForCheckin
                    }
                    if let scope = model.scope(of: .boxOffice), model.canSell {
                        section("Taquilla", scope: scope, detail: "Vender a quien llega sin registro. Cobrar lo que le falta a un registro se hace desde su registro o desde el escáner.") {
                            Button { openBoxOffice(model.details?.sessions ?? []) } label: {
                                Label("Vender en puerta", systemImage: "banknote")
                            }
                            .buttonStyle(.amistad(.inverse, fullWidth: true))
                            if !model.canCheckIn {
                                // Sin Entrada no hay lista: se busca en el servidor a quien se le va a cobrar.
                                Button("Buscar un registro para cobrar") { openRoster(model.details?.sessions ?? []) }
                                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                            }
                        }
                    }
                    if let scope = model.scope(of: .totals), model.canSeeTotals {
                        section("Totales", scope: scope, detail: "Inscritos, llegadas y pagos, para el corte de caja.") {
                            Button("Ver totales", action: openTotals)
                                .buttonStyle(.amistad(.inverse, fullWidth: true))
                        }
                    }
                    if let scope = model.scope(of: .coordination), model.canCoordinate {
                        section("Equipo", scope: scope, detail: "Dar y quitar permisos a quienes sirven contigo.") {
                            Button("Ver equipo", action: openTeam)
                                .buttonStyle(.amistad(.inverse, fullWidth: true))
                        }
                    }
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Evento")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.sync() }
        // Al aparecer y cada vez que cambian mis permisos en el evento (la notificación «te dieron Entrada» puede
        // abrirla antes de que lleguen).
        .task(id: model.permissionKey) { await model.loadDetails() }
        .task(id: model.permissionKey) { await model.open() }
        .task { await model.loadPending() }
        // Otra pantalla guardó o borró la lista.
        .task(id: model.rosterKey) { await model.reload() }
        // Con la pantalla a la vista, la lista se actualiza sola cada cierto tiempo.
        .task { await model.keepSynced() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.sync() }
            }
        }
    }

    private func section<Action: View>(_ title: String, scope: String, detail: String, @ViewBuilder action: () -> Action) -> some View {
        VStack(alignment: .leading, spacing: Space.s10) {
            Text(title)
                .textStyle(.heading)
                .foregroundStyle(palette.ink)
            Text(scope)
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
            Text(detail)
                .textStyle(.callout)
                .foregroundStyle(palette.inkMuted)
            action()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .amistadCard()
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            Text("Mis permisos")
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            VStack(spacing: 0) {
                ForEach(model.permissionRows) { row in
                    ListRow(title: row.title, subtitle: [row.scope, row.expiry].compactMap { $0 }.joined(separator: "\n")) {
                        Image(systemName: "checkmark.shield")
                            .foregroundStyle(palette.inkMuted)
                            .frame(width: Size.avatar)
                    } trailing: {
                        EmptyView()
                    }
                    .padding(.vertical, Space.s6)
                }
            }
            .amistadCard(padding: Space.s14)
        }
    }

    private var rosterCard: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: Space.s10) {
                Text("Lista de asistentes")
                    .textStyle(.heading)
                    .foregroundStyle(palette.ink)
                if let summary = model.rosterSummary {
                    Text(summary)
                        .textStyle(.body)
                        .foregroundStyle(palette.ink)
                }
                if let age = model.rosterAge(at: context.date) {
                    Text(age)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
                if let notice = model.rosterNotice(at: context.date) {
                    Banner(notice.text, tone: notice.isWarning ? .warning : .info)
                }
                if model.roster != nil {
                    Button("Ver la lista y buscar") { openRoster(model.details?.sessions ?? []) }
                        .buttonStyle(.amistad(.inverse, fullWidth: true))
                } else if model.isSyncing {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
                Button {
                    Task { await model.sync() }
                } label: {
                    if model.isSyncing, model.roster != nil {
                        ProgressView()
                    } else {
                        Text(model.roster == nil ? "Descargar la lista" : "Actualizar ahora")
                    }
                }
                .buttonStyle(.amistad(.outline, height: .medium))
                .disabled(model.isSyncing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .amistadCard()
        }
    }

    @ViewBuilder
    private var askForCheckin: some View {
        Banner("Para ver la lista y buscar a la gente necesitas el permiso de Entrada en este evento.")
        requestButton
    }

    @ViewBuilder
    private var noPermissions: some View {
        Banner("No tienes permisos vigentes en este evento.", tone: .warning)
        requestButton
    }

    @ViewBuilder
    private var requestButton: some View {
        if let problem = model.requestProblem {
            Banner(problem, tone: .warning)
        }
        if model.hasPendingCheckinRequest {
            Text("Solicitud enviada. Tu líder de equipo la revisa desde el panel.")
                .textStyle(.callout)
                .foregroundStyle(palette.inkMuted)
        } else if model.hasEnded {
            Text("Este evento ya terminó.")
                .textStyle(.callout)
                .foregroundStyle(palette.inkMuted)
        } else {
            Button {
                Task { await model.requestCheckin() }
            } label: {
                if model.isRequesting {
                    ProgressView()
                } else {
                    Text("Pedir permiso de Entrada")
                }
            }
            .buttonStyle(.amistad(.inverse, fullWidth: true))
            .disabled(!model.canRequestCheckin || model.isRequesting)
        }
    }
}

#Preview {
    NavigationStack {
        StaffEventScreen(model: .preview(), openRoster: { _ in }, openScanner: {})
    }
    .amistadTheme(.servidores, dark: true)
}
