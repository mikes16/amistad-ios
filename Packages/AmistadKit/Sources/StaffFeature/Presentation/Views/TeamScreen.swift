import AmistadCore
import AmistadDesign
import SwiftUI

/// El equipo de un evento: cada persona con sus permisos, de qué alcance y hasta cuándo. Yo aparezco sin poder
/// editarme; Coordinación se ve pero no se cambia; lo de fuera de mi alcance, tampoco. Tocar a alguien abre sus
/// permisos para cambiarlos (`TeamMemberSheet`). Arriba, las solicitudes de acceso pendientes: aprobar (con el mismo
/// editor) o rechazar (confirmado).
public struct TeamScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: TeamViewModel
    @State private var confirmingReject: TeamViewModel.RequestRow?

    public init(model: TeamViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s16) {
                Text("Equipo")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(model.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if let notice = model.closedNotice {
                    Banner(notice, tone: .warning)
                } else {
                    Text(model.scope)
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                    if let problem = model.problem {
                        Banner(problem, tone: .warning)
                    }
                    if model.rows.isEmpty, model.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if let notice = model.requestsNotice {
                        Banner(notice, tone: .warning)
                    }
                    if !model.requestRows.isEmpty {
                        Text("Solicitudes de acceso")
                            .overlineStyle()
                            .foregroundStyle(palette.inkMuted)
                        ForEach(model.requestRows) { row in
                            request(row)
                        }
                    }
                    ForEach(model.rows) { row in
                        member(row)
                    }
                    Text("Para sumar a alguien que todavía no está en el equipo, que pida acceso desde la app: su solicitud aparece aquí.")
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Equipo")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task { await model.open() }
        .sheet(item: $model.editing) { editor in
            TeamMemberSheet(model: editor)
        }
        .confirmationDialog(
            "¿Rechazar la solicitud?",
            isPresented: Binding(get: { confirmingReject != nil }, set: { if !$0 { confirmingReject = nil } }),
            titleVisibility: .visible,
            presenting: confirmingReject
        ) { row in
            Button("Rechazar", role: .destructive) { Task { await model.reject(row.id) } }
        } message: { row in
            Text("\(row.name) no recibe permisos en este evento. Puede volver a pedirlos.")
        }
    }

    private func request(_ row: TeamViewModel.RequestRow) -> some View {
        VStack(alignment: .leading, spacing: Space.s10) {
            HStack {
                Avatar(name: row.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).textStyle(.heading).foregroundStyle(palette.ink)
                    Text(row.detail).textStyle(.caption).foregroundStyle(palette.inkMuted)
                }
                Spacer()
            }
            if let note = row.note {
                Text(note).textStyle(.caption).foregroundStyle(palette.warningText)
            }
            HStack(spacing: Space.s10) {
                if row.canApprove {
                    Button("Aprobar") { model.approve(row.id) }
                        .buttonStyle(.amistad(.primary, height: .medium, fullWidth: true))
                }
                Button("Rechazar") { confirmingReject = row }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(model.rejecting != nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .amistadCard(padding: Space.s14)
    }

    private func member(_ row: TeamViewModel.MemberRow) -> some View {
        Button {
            model.edit(row.id)
        } label: {
            VStack(alignment: .leading, spacing: Space.s8) {
                HStack {
                    Avatar(name: row.name)
                    Text(row.name).textStyle(.heading).foregroundStyle(palette.ink)
                    if row.isMe { StatusTag("Tú") }
                    Spacer()
                    if row.canEdit { RowChevron() }
                }
                ForEach(row.grants) { grant in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Space.s6) {
                            Text(grant.title).textStyle(.bodyStrong).foregroundStyle(palette.ink)
                            if grant.expired { StatusTag("Vencido", tone: .warning) }
                        }
                        Text([grant.scope, grant.expiry, grant.note].compactMap { $0 }.joined(separator: " · "))
                            .textStyle(.caption)
                            .foregroundStyle(palette.inkMuted)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .amistadCard(padding: Space.s14)
        }
        .buttonStyle(.plain)
        .disabled(!row.canEdit)
    }
}

/// Los permisos de una persona, para cambiarlos como conjunto: cada uno con su permiso, su alcance y si vence (topado
/// por mi Coordinación). Lo que no se acepta queda junto a su permiso.
struct TeamMemberSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: TeamMemberEditor

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s16) {
                    if let notice = model.updateNotice {
                        Banner(notice, tone: .warning)
                    } else if let problem = model.problem {
                        Banner(problem, tone: .warning)
                    }
                    ForEach($model.drafts) { $draft in
                        draftCard($draft)
                            .disabled(model.needsUpdate)
                    }
                    Button {
                        model.add()
                    } label: {
                        Label("Dar otro permiso", systemImage: "plus")
                    }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(model.scopeOptions.isEmpty || model.needsUpdate)
                    if !model.readOnly.isEmpty {
                        VStack(alignment: .leading, spacing: Space.s6) {
                            Text("No se cambian desde aquí")
                                .overlineStyle()
                                .foregroundStyle(palette.inkMuted)
                            ForEach(model.readOnly) { grant in
                                Text("\(grant.permission.title) · \(readOnlyReason(grant))")
                                    .textStyle(.callout)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                    }
                }
                .padding(Space.s20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(palette.bg)
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }.disabled(model.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await model.save() }
                    } label: {
                        if model.isSaving { ProgressView() } else { Text(model.saveTitle) }
                    }
                    .disabled(model.isSaving || model.needsUpdate)
                }
            }
        }
        .interactiveDismissDisabled(model.isSaving)
    }

    private func readOnlyReason(_ grant: TeamGrant) -> String {
        if grant.permission == .coordination { return "la da la iglesia desde el panel" }
        if grant.permission == .unknown { return "esta versión no lo conoce" }
        return "fuera de tu alcance"
    }

    private func draftCard(_ draft: Binding<TeamMemberEditor.Draft>) -> some View {
        VStack(alignment: .leading, spacing: Space.s10) {
            Picker("Permiso", selection: draft.permission) {
                ForEach(model.permissionOptions, id: \.self) { permission in
                    Text(permission.title).tag(permission)
                }
            }
            .pickerStyle(.segmented)
            Picker("Alcance", selection: draft.scope) {
                ForEach(model.scopeOptions) { option in
                    Text(option.title).tag(option.scope)
                }
            }
            Toggle("Vence", isOn: draft.expires)
                .amistadSwitch()
            if draft.wrappedValue.expires {
                // Uno que no se tocó se queda como llegó (también si ya venció): el selector no lo mueve.
                DatePicker(
                    "Vence el",
                    selection: draft.expiresAt,
                    in: (TeamMemberEditor.isUntouched(draft.wrappedValue) ? Date.distantPast : Date())...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                    .environment(\.locale, Fmt.locale)
            }
            if let hint = model.expiryHint(for: draft.wrappedValue.scope) {
                Text(hint).textStyle(.caption).foregroundStyle(palette.inkMuted)
            }
            if let error = draft.wrappedValue.error {
                Text(error).textStyle(.caption).foregroundStyle(palette.warningText)
            }
            Button("Quitar este permiso", role: .destructive) { model.remove(draft.wrappedValue.id) }
                .buttonStyle(.plain)
                .foregroundStyle(palette.warningText)
        }
        .amistadCard(padding: Space.s14)
    }
}

#Preview {
    NavigationStack {
        TeamScreen(model: .preview())
    }
    .amistadTheme(.servidores, dark: true)
}
