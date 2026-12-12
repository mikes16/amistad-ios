import AmistadCore
import AmistadDesign
import SwiftUI

/// «Mi familia»: adultos primero y luego hijos, con su parentesco, su edad y si tienen cuenta o una invitación
/// vigente. Agregar y editar van en una hoja; invitar abre la hoja de compartir del sistema con el enlace (una sola
/// vez); salir, al pie, con su confirmación.
///
/// - Parameters (de `init`):
///   - openRegistration: un registro que impide quitar a alguien: la app abre su detalle.
///   - openMyEvents: la lista de espera que impide quitar a alguien: la app abre «Mis eventos».
public struct FamilyScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: FamilyViewModel
    @State private var form: MemberFormViewModel?
    @State private var reinviting: FamilyViewModel.Row?
    @State private var cancelling: FamilyViewModel.Row?
    @State private var isConfirmingLeave = false
    private let openRegistration: (String) -> Void
    private let openMyEvents: () -> Void

    public init(model: FamilyViewModel, openRegistration: @escaping (String) -> Void, openMyEvents: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.openRegistration = openRegistration
        self.openMyEvents = openMyEvents
    }

    public var body: some View {
        content
            .background(palette.bg)
            .navigationTitle("Mi familia")
            .navigationBarTitleDisplayMode(.large)
            .task(id: model.reloadKey) { await model.load() }
            .onChange(of: model.isSignedIn) { _, signedIn in
                // La sesión terminó (aquí o porque venció): no queda familia que mostrar.
                if !signedIn { dismiss() }
            }
            .sheet(item: $form) { form in
                MemberFormSheet(model: form) { target in
                    // Lo que impide quitar a alguien: se cierra la hoja y se abre ahí.
                    self.form = nil
                    switch target {
                    case .registration(let id): openRegistration(id)
                    case .myEvents: openMyEvents()
                    }
                }
            }
            // El enlace se comparte una vez: al cerrar la hoja se suelta.
            .sheet(item: Binding(get: { model.sharing }, set: { if $0 == nil { model.shareClosed() } })) { link in
                FamilyShareSheet(items: [link.message, link.url])
                    .presentationDetents([.medium, .large])
            }
            .confirmationDialog(
                "¿Volver a invitar a \(reinviting.map { FamilyText.firstName($0.name) } ?? "")?",
                isPresented: Binding(get: { reinviting != nil }, set: { if !$0 { reinviting = nil } }),
                titleVisibility: .visible,
                presenting: reinviting
            ) { row in
                Button("Crear otro enlace") {
                    Task { await model.invite(row.id) }
                }
            } message: { _ in
                Text("Se crea un enlace nuevo y el anterior deja de servir.")
            }
            .confirmationDialog(
                "¿Cancelar la invitación?",
                isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }),
                titleVisibility: .visible,
                presenting: cancelling
            ) { row in
                Button("Cancelar invitación", role: .destructive) {
                    Task { await model.cancelInvitation(row.id) }
                }
            } message: { row in
                Text("El enlace que le mandaste a \(FamilyText.firstName(row.name)) deja de servir.")
            }
            .confirmationDialog(FamilyViewModel.leaveTitle, isPresented: $isConfirmingLeave, titleVisibility: .visible) {
                Button("Salir de la familia", role: .destructive) {
                    Task { await model.leave() }
                }
            } message: {
                Text(FamilyViewModel.leaveMessage)
            }
            .alert(
                model.notice?.title ?? "",
                isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }),
                presenting: model.notice
            ) { _ in
                Button("Entendido", role: .cancel) {}
            } message: { notice in
                Text(notice.message)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorIcon: error.icon, emptyTitle: "", emptyIcon: .family) {
                Task { await model.load() }
            }
        case .empty:
            ContentUnavailableView {
                Label("Tu cuenta todavía no tiene familia", icon: .family, size: .emptyState)
            } description: {
                Text("Pide ayuda en la iglesia para darla de alta.")
            }
        case .loaded:
            list
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s12) {
                Text("Los adultos con cuenta ven los mismos boletos y pueden inscribir a todos.")
                    .textStyle(.body)
                    .foregroundStyle(palette.inkMuted)
                if !model.adults.isEmpty {
                    section("Adultos", rows: model.adults)
                }
                if !model.children.isEmpty {
                    section("Hijos", rows: model.children)
                }
                Button {
                    form = model.makeForm()
                } label: {
                    ListRow(title: "Agregar a alguien") {
                        // El círculo de `plus.circle` lo pone la fila: un aro del tamaño del símbolo.
                        IconCircle(.add, style: .ring)
                            .foregroundStyle(palette.brandText)
                            .frame(width: Size.avatar)
                    } trailing: {
                        EmptyView()
                    }
                }
                .buttonStyle(.plain)
                if let hint = model.inviteHint {
                    Banner(hint)
                }
                if model.canLeave || model.isLeaving {
                    Button {
                        isConfirmingLeave = true
                    } label: {
                        if model.isLeaving {
                            ProgressView()
                        } else {
                            Text("Salir de la familia")
                        }
                    }
                    .buttonStyle(.amistad(.outline, fullWidth: true))
                    .disabled(model.isLeaving)
                    .padding(.top, Space.s20)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.s20)
        }
    }

    private func section(_ title: String, rows: [FamilyViewModel.Row]) -> some View {
        VStack(alignment: .leading, spacing: Space.s8) {
            Text(title)
                .overlineStyle()
                .foregroundStyle(palette.inkMuted)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    memberRow(row)
                        .padding(.vertical, Space.s6)
                }
            }
            .amistadCard(padding: Space.s14)
        }
    }

    private func memberRow(_ row: FamilyViewModel.Row) -> some View {
        ListRow(title: row.name, subtitle: subtitle(row)) {
            Avatar(name: row.name)
        } trailing: {
            trailing(row)
        }
    }

    /// El parentesco y la edad, y si no tiene cuenta, su invitación.
    private func subtitle(_ row: FamilyViewModel.Row) -> String? {
        var lines = row.detail.map { [$0] } ?? []
        switch row.status {
        case .invited(let text): lines.append(text)
        case .noAccount: lines.append("Sin cuenta todavía")
        case .account, .none: break
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    @ViewBuilder
    private func trailing(_ row: FamilyViewModel.Row) -> some View {
        if row.isBusy {
            ProgressView()
        } else if row.status == .account {
            StatusTag("Con cuenta", tone: .success)
        } else if row.isInvited {
            Menu {
                if row.canInvite {
                    Button("Volver a invitar") { reinviting = row }
                }
                Button("Cancelar invitación", role: .destructive) { cancelling = row }
                if row.isEditable {
                    Button("Editar") { form = model.makeForm(for: row.id) }
                }
            } label: {
                Label("Invitación de \(row.name)", icon: .ellipsis)
                    .labelStyle(.iconOnly)
                    .frame(minWidth: Size.touchMin, minHeight: Size.touchMin)
            }
        } else {
            HStack(spacing: Space.s8) {
                if row.canInvite {
                    Button("Invitar") {
                        Task { await model.invite(row.id) }
                    }
                    .buttonStyle(.amistad(.primary, height: .small))
                }
                if row.isEditable {
                    Button("Editar") { form = model.makeForm(for: row.id) }
                        .buttonStyle(.amistad(.tint, height: .small))
                        .accessibilityLabel("Editar a \(row.name)")
                }
            }
        }
    }
}

#Preview("Mi familia") {
    NavigationStack {
        FamilyScreen(model: .preview(), openRegistration: { _ in }, openMyEvents: {})
    }
    .amistadTheme(.amistad)
}

#Preview("Sin conexión") {
    NavigationStack {
        FamilyScreen(model: .preview(.offline), openRegistration: { _ in }, openMyEvents: {})
    }
    .amistadTheme(.amistad)
}
