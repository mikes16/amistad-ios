import AmistadCore
import AmistadDesign
import SwiftUI

/// Agregar a alguien o editarlo, en una hoja: nombre, adulto o hijo, parentesco y fecha de nacimiento. Al editar,
/// también «Quitar de la familia», con su confirmación; si tiene lugar en eventos, dice cuáles y lleva a ellos
/// (`openPlace`).
public struct MemberFormSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: MemberFormViewModel
    @State private var isConfirmingRemoval = false
    private let openPlace: (MemberFormViewModel.Blocked.Place.Target) -> Void

    public init(model: MemberFormViewModel, openPlace: @escaping (MemberFormViewModel.Blocked.Place.Target) -> Void = { _ in }) {
        _model = State(initialValue: model)
        self.openPlace = openPlace
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s20) {
                    if model.sessionChanged {
                        Banner("Tu sesión cambió. Cierra y vuelve a intentarlo.", tone: .warning)
                    }
                    if let problem = model.problem {
                        Banner(problem, tone: .warning)
                    }
                    fields
                    if let blocked = model.blocked {
                        blockedCard(blocked)
                    }
                    if model.isEditing {
                        Button(role: .destructive) {
                            isConfirmingRemoval = true
                        } label: {
                            if model.isRemoving {
                                ProgressView()
                            } else {
                                Text("Quitar de la familia")
                            }
                        }
                        .buttonStyle(.amistad(.outline, fullWidth: true))
                        .disabled(!model.canRemove)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.s20)
            }
            .background(palette.bg)
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                        .disabled(model.isSaving || model.isRemoving)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await model.save() }
                } label: {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Text(model.saveTitle)
                    }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(!model.canSave)
                .padding(.horizontal, Space.s20)
                .padding(.vertical, Space.s12)
                .background(palette.bg)
            }
            .confirmationDialog("¿Quitar a \(FamilyText.firstName(model.name)) de la familia?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
                Button("Quitar de la familia", role: .destructive) {
                    Task { await model.remove() }
                }
            } message: {
                Text("Deja de aparecer en tu familia y ya no se puede registrar a eventos desde la app.")
            }
        }
        .interactiveDismissDisabled(model.isSaving || model.isRemoving)
        .onChange(of: model.isDone) { _, done in
            if done { dismiss() }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: Space.s20) {
            FieldBox(title: "Nombre", problem: model.problems[.name]) {
                TextField("Nombre", text: $model.name, prompt: Text("Nombre y apellido"))
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: Space.s8) {
                Text("¿Adulto o hijo?")
                    .textStyle(.label)
                    .foregroundStyle(palette.ink)
                Picker("¿Adulto o hijo?", selection: $model.role) {
                    Text("Adulto").tag(FamilyMember.Role.adult)
                    Text("Hijo o hija").tag(FamilyMember.Role.child)
                }
                .pickerStyle(.segmented)
                problemText(model.problems[.role])
            }
            VStack(alignment: .leading, spacing: Space.s8) {
                Text("Parentesco")
                    .textStyle(.label)
                    .foregroundStyle(palette.ink)
                FlowChips(options: MemberFormViewModel.relationships, selection: $model.relationship)
                problemText(model.problems[.relationship])
            }
            BirthDateField(
                date: $model.birthDate,
                isOptional: !model.needsBirthDate,
                today: model.today,
                problem: model.problems[.birthDate]
            )
        }
    }

    @ViewBuilder
    private func problemText(_ problem: String?) -> some View {
        if let problem {
            Text(problem)
                .textStyle(.caption)
                .foregroundStyle(palette.warningText)
        }
    }

    private func blockedCard(_ blocked: MemberFormViewModel.Blocked) -> some View {
        VStack(alignment: .leading, spacing: Space.s10) {
            Banner(blocked.message, tone: .warning)
            VStack(spacing: 0) {
                ForEach(blocked.places) { place in
                    Button {
                        openPlace(place.target)
                    } label: {
                        ListRow(title: place.title, subtitle: place.target == .myEvents ? "Ver en Mis eventos" : "Ver el registro") {
                            Image(systemName: place.target == .myEvents ? "hourglass" : "ticket")
                                .foregroundStyle(palette.inkMuted)
                                .frame(width: Size.avatar)
                        } trailing: {
                            RowChevron()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .amistadCard(padding: Space.s14)
        }
    }
}

/// Los parentescos como fichas que se eligen tocando.
private struct FlowChips: View {
    let options: [FamilyMember.Relationship]
    @Binding var selection: FamilyMember.Relationship

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Space.s8, alignment: .leading)], alignment: .leading, spacing: Space.s8) {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    FilterChip(FamilyText.choice(option), isSelected: selection == option)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == option ? .isSelected : [])
            }
        }
    }
}

#Preview("Agregar") {
    MemberFormSheet(model: .preview())
        .amistadTheme(.amistad)
}

#Preview("Editar") {
    MemberFormSheet(model: .preview(editing: true))
        .amistadTheme(.amistad)
}
