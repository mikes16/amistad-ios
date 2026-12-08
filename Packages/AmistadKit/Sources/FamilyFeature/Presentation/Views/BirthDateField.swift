import AmistadCore
import AmistadDesign
import SwiftUI

/// La fecha de nacimiento de un familiar: un campo que no se escribe. Al tocarlo abre el selector de fecha del
/// sistema en una hoja, de 1900 a hoy (sin fechas futuras). Muestra la fecha corta: «12 mar 2017».
struct BirthDateField: View {
    @Environment(\.palette) private var palette
    @Binding var date: CalendarDay?
    /// Para un adulto es opcional; para un hijo, obligatoria.
    let isOptional: Bool
    let today: CalendarDay
    let problem: String?
    @State private var isPicking = false

    init(date: Binding<CalendarDay?>, isOptional: Bool, today: CalendarDay, problem: String?) {
        _date = date
        self.isOptional = isOptional
        self.today = today
        self.problem = problem
    }

    var body: some View {
        FieldBox(
            title: "Fecha de nacimiento",
            isOptional: isOptional,
            help: "La usamos para saber si paga boleto.",
            problem: problem
        ) {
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
            BirthDateSheet(date: $date, canClear: isOptional, today: today)
                .presentationDetents([.medium])
        }
    }
}

/// El selector de fecha. «Listo» guarda lo elegido; «Quitar fecha» la borra (solo si es opcional).
private struct BirthDateSheet: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @Binding var date: CalendarDay?
    let canClear: Bool
    let today: CalendarDay
    @State private var picked: Date

    init(date: Binding<CalendarDay?>, canClear: Bool, today: CalendarDay) {
        _date = date
        self.canClear = canClear
        self.today = today
        _picked = State(initialValue: (date.wrappedValue ?? today).date ?? Date())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.s8) {
                DatePicker("Fecha de nacimiento", selection: $picked, in: range, displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.timeZone, ChurchTime.timeZone)
                    .environment(\.calendar, ChurchTime.calendar)
                if canClear, date != nil {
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

    /// De la primera fecha que acepta la API a hoy, en la hora de la iglesia.
    private var range: ClosedRange<Date> {
        (MemberFormViewModel.earliestBirthDate.date ?? .distantPast)...(today.date ?? Date())
    }
}
