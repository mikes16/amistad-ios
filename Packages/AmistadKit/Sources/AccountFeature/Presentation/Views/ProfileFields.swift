import AmistadCore
import AmistadDesign
import SwiftUI

/// Nombre, celular y fecha de nacimiento, con los campos del design system. Lo usan «Completar perfil» y
/// «Mi cuenta».
struct ProfileFields: View {
    @Binding var form: ProfileForm
    let problems: [ProfileField: String]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            FieldBox(title: "Nombre completo", problem: problems[.name]) {
                TextField("Nombre completo", text: $form.name, prompt: Text("Como te conocen en la iglesia"))
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }
            FieldBox(title: "Celular", isOptional: true, problem: problems[.phone]) {
                TextField("Celular", text: $form.phone, prompt: Text("10 dígitos"))
                    .textContentType(.telephoneNumber)
                    .keyboardType(.phonePad)
            }
            BirthDateField(date: $form.birthDate, problem: problems[.birthDate])
        }
    }
}

/// Un campo del formulario: su nombre arriba, la caja de 52 pt y, debajo, lo que está mal o la ayuda.
/// Ver las fichas `TextField` y `PickerField`.
struct FieldBox<Field: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var isOptional = false
    var help: String?
    let problem: String?
    @ViewBuilder let field: () -> Field

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s6) {
            HStack(spacing: Space.s6) {
                Text(title)
                    .textStyle(.label)
                    .foregroundStyle(palette.ink)
                if isOptional {
                    Text("Opcional")
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .accessibilityElement(children: .combine)

            field()
                .textStyle(.body)
                .foregroundStyle(palette.ink)
                .padding(.horizontal, Space.s14)
                .frame(maxWidth: .infinity, minHeight: Size.fieldHeight, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .strokeBorder(problem == nil ? palette.borderStrong : palette.warningText, lineWidth: problem == nil ? 1 : 1.5)
                }

            if let problem {
                Text(problem)
                    .textStyle(.caption)
                    .foregroundStyle(palette.warningText)
            } else if let help {
                Text(help)
                    .textStyle(.caption)
                    .foregroundStyle(palette.inkMuted)
            }
        }
    }
}

/// La fecha de nacimiento: un campo que no se escribe. Al tocarlo abre una rueda de fecha en una hoja,
/// en un año cercano al esperado. Muestra la fecha corta: «14 may 1990».
struct BirthDateField: View {
    @Environment(\.palette) private var palette
    @Binding var date: CalendarDay?
    let problem: String?
    @State private var isPicking = false

    var body: some View {
        FieldBox(title: "Fecha de nacimiento", isOptional: true, problem: problem) {
            Button {
                isPicking = true
            } label: {
                HStack(spacing: Space.s12) {
                    Text(date.map(Fmt.shortDate) ?? "Elegir fecha")
                        .foregroundStyle(date == nil ? palette.inkMuted : palette.ink)
                    Spacer(minLength: 0)
                    Image(systemName: "calendar")
                        .foregroundStyle(palette.inkMuted)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: Size.fieldHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fecha de nacimiento")
            .accessibilityValue(date.map(Fmt.shortDate) ?? "Sin elegir")
        }
        .sheet(isPresented: $isPicking) {
            BirthDateSheet(date: $date)
                .presentationDetents([.medium])
        }
    }
}

/// La rueda de fecha. «Listo» guarda lo elegido; «Quitar fecha» la borra.
private struct BirthDateSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Binding var date: CalendarDay?
    @State private var picked: Date

    init(date: Binding<CalendarDay?>) {
        _date = date
        let start = date.wrappedValue ?? ProfileForm.suggestedBirthDate
        _picked = State(initialValue: start.date ?? Date())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.s8) {
                DatePicker("Fecha de nacimiento", selection: $picked, in: range, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.timeZone, ChurchTime.timeZone)
                    .environment(\.calendar, ChurchTime.calendar)
                if date != nil {
                    Button("Quitar fecha", role: .destructive) {
                        date = nil
                        dismiss()
                    }
                    .frame(minHeight: Size.touchMin)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(palette.bg)
            .navigationTitle("Fecha de nacimiento")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") {
                        date = CalendarDay(picked)
                        dismiss()
                    }
                }
            }
        }
    }

    /// De la primera fecha que acepta la API a hoy.
    private var range: ClosedRange<Date> {
        (ProfileForm.earliestBirthDate.date ?? .distantPast)...Date()
    }
}
