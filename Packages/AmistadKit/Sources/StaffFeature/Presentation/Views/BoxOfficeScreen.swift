import AmistadCore
import AmistadDesign
import SwiftUI

/// Vender en puerta, en tres pasos: quiénes, la cotización y el cobro. Con un cobro sin confirmar en el evento (de esta
/// pantalla o de otra, también de antes de reiniciar) solo se ve ese cobro, con «Revisar»; salir no lo olvida. Siempre
/// hay salida, salvo con un cobro en camino. Al vender: los boletos con su código (solo aquí), «Marcar entrada ahora»
/// (con Entrada) y «Vender a otra persona».
public struct BoxOfficeScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: BoxOfficeViewModel
    /// La persona a la que se le está poniendo la fecha de nacimiento.
    @State private var editingBirthDate: BirthDateEdit?
    private let canCheckIn: Bool
    private let admit: (RosterRegistration) -> Void
    private let openRoster: ([StaffSession]) -> Void

    /// - Parameters:
    ///   - canCheckIn: tengo Entrada: se ofrece marcar la entrada de lo vendido.
    ///   - admit: «Marcar entrada ahora» con el registro vendido (en el escáner).
    ///   - openRoster: buscar en la lista (alguien ya tiene lugar), con las funciones que se conocen del evento.
    public init(
        model: BoxOfficeViewModel,
        canCheckIn: Bool,
        admit: @escaping (RosterRegistration) -> Void,
        openRoster: @escaping ([StaffSession]) -> Void
    ) {
        _model = State(initialValue: model)
        self.canCheckIn = canCheckIn
        self.admit = admit
        self.openRoster = openRoster
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s16) {
                Text("Taquilla · \(model.scope)")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(model.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if let notice = model.notice {
                    Banner(notice)
                }
                if let notice = model.closedNotice {
                    Banner(notice, tone: .warning)
                    if let pending = model.pending {
                        pendingView(pending)
                    } else {
                        Button("Cerrar") { dismiss() }
                            .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    }
                } else if let pending = model.pending {
                    pendingView(pending)
                } else {
                    if let problem = model.problem {
                        Banner(problem, tone: .warning)
                    }
                    switch model.step {
                    case .people: people
                    case .quote: quote
                    case .charge: charge
                    case .sold: sold
                    }
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Vender en puerta")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(!model.canLeave)
        .interactiveDismissDisabled(!model.canLeave)
        .task { await model.open() }
        .sheet(item: $editingBirthDate) { edit in
            BirthDateSheet(initial: edit.initial) { day in
                if let day { model.update(edit.id) { $0.birthDate = day } }
                editingBirthDate = nil
            }
            .presentationDetents([.medium])
        }
    }

    private func pendingView(_ pending: PendingCharges.State) -> some View {
        PendingChargeView(
            state: pending,
            isSending: model.isCharging,
            review: { Task { await model.review() } },
            discard: { Task { await model.discardPending() } },
            leave: { dismiss() }
        )
    }

    // MARK: - Quiénes

    private var people: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            if model.loadFailed {
                Button("Reintentar") { Task { await model.open() } }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(model.isLoading)
            }
            if model.needsSession {
                VStack(alignment: .leading, spacing: Space.s8) {
                    Text("Función")
                        .textStyle(.label)
                        .foregroundStyle(palette.ink)
                    ForEach(model.sessionOptions) { session in
                        choice(StaffText.session(session), selected: model.sessionId == session.id) { model.sessionId = session.id }
                    }
                    if model.noSessionToSell {
                        Text("No hay ninguna función de este evento que puedas vender en los próximos días.")
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                    if let problem = model.fieldErrors["sessionId"] {
                        Text(problem).textStyle(.caption).foregroundStyle(palette.warningText)
                    }
                }
            }
            ForEach(model.people) { person in
                personCard(person)
            }
            if let general = model.fieldErrors["general"] {
                Banner(general, tone: .warning)
            }
            Button {
                model.addPerson()
            } label: {
                Label("Agregar otra persona", systemImage: "plus")
            }
            .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
            Text("¿Ya tiene registro? Búscalo en la lista: si le falta pagar, se le cobra desde su registro.")
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
            Button("Buscar en la lista") { openRoster(model.sessions) }
                .buttonStyle(.amistad(.tonal, height: .medium, fullWidth: true))
            Button {
                Task { await model.requestQuote() }
            } label: {
                if model.isQuoting { ProgressView() } else { Text("Ver precio") }
            }
            .buttonStyle(.amistad(.primary, fullWidth: true))
            .disabled(!model.canQuote || model.isLoading)
        }
    }

    /// Una persona, por su identidad: quitar a otra (o a esta, con su campo en uso) no cambia a quién se escribe.
    private func personCard(_ person: BoxOfficeViewModel.PersonDraft) -> some View {
        let index = model.people.firstIndex { $0.id == person.id } ?? 0
        return VStack(alignment: .leading, spacing: Space.s12) {
            HStack {
                Text("Persona \(index + 1)")
                    .textStyle(.heading)
                    .foregroundStyle(palette.ink)
                Spacer()
                if model.people.count > 1 {
                    Button("Quitar", role: .destructive) { model.removePerson(person.id) }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.warningText)
                }
            }
            FieldBox(title: "Nombre completo", problem: model.fieldErrors["name.\(index)"]) {
                TextField("Nombre completo", text: binding(person.id, \.name), prompt: Text("Nombre y apellido"))
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }
            FieldBox(title: "Celular", isOptional: true, problem: model.fieldErrors["phone.\(index)"]) {
                TextField("Celular", text: binding(person.id, \.phone), prompt: Text("10 dígitos"))
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
            }
            birthDate(person, index: index)
        }
        .amistadCard()
        .disabled(!model.canEdit)
    }

    /// La fecha de nacimiento: vacía hasta que el cajero la pone (sin ella, precio de adulto).
    @ViewBuilder
    private func birthDate(_ person: BoxOfficeViewModel.PersonDraft, index: Int) -> some View {
        if let day = person.birthDate {
            VStack(alignment: .leading, spacing: Space.s4) {
                HStack {
                    Text("Nació el \(Fmt.shortDate(day))")
                        .textStyle(.callout)
                        .foregroundStyle(palette.ink)
                    Spacer()
                    Button("Cambiar") { editingBirthDate = BirthDateEdit(id: person.id, initial: day.date ?? Date()) }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.brandText)
                    Button("Quitar") { model.update(person.id) { $0.birthDate = nil } }
                        .buttonStyle(.plain)
                        .foregroundStyle(palette.warningText)
                }
                if let problem = model.fieldErrors["birthDate.\(index)"] {
                    Text(problem).textStyle(.caption).foregroundStyle(palette.warningText)
                }
            }
        } else {
            Button {
                editingBirthDate = BirthDateEdit(id: person.id, initial: BirthDateEdit.defaultDate)
            } label: {
                Label("Agregar fecha de nacimiento (precio de niño)", systemImage: "calendar")
                    .textStyle(.callout)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.brandText)
        }
    }

    /// Un campo de una persona, por su identidad.
    private func binding(_ id: Int, _ keyPath: WritableKeyPath<BoxOfficeViewModel.PersonDraft, String>) -> Binding<String> {
        Binding(
            get: { model.person(id)?[keyPath: keyPath] ?? "" },
            set: { value in model.update(id) { $0[keyPath: keyPath] = value } }
        )
    }

    // MARK: - Cotización

    @ViewBuilder
    private var quote: some View {
        if let quote = model.quote {
            VStack(alignment: .leading, spacing: Space.s16) {
                VStack(spacing: 0) {
                    ForEach(Array(quote.lines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.name).textStyle(.bodyStrong).foregroundStyle(palette.ink)
                                if let label = line.priceLabel?.localized {
                                    Text(label).textStyle(.caption).foregroundStyle(palette.inkMuted)
                                }
                            }
                            Spacer()
                            Text(Fmt.money(line.amountCents)).textStyle(.bodyStrong).foregroundStyle(palette.ink)
                        }
                        .padding(.vertical, Space.s8)
                    }
                }
                .amistadCard(padding: Space.s14)
                total(quote.totalCents)
                if let places = model.placesLeft {
                    Text(places).textStyle(.callout).foregroundStyle(palette.inkMuted)
                }
                if !model.methodOptions.isEmpty {
                    Text("Acepta: " + model.methodOptions.map(BoxOfficeText.method).joined(separator: " o "))
                        .textStyle(.callout)
                        .foregroundStyle(palette.inkMuted)
                }
                Button("Continuar al cobro") { model.startCharge() }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
                Button("Cambiar personas") { model.editPeople() }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
            }
        } else {
            // El precio cambió y el nuevo todavía no llega: sin total, nunca «Cobrar» con el de antes.
            VStack(alignment: .leading, spacing: Space.s16) {
                Button {
                    Task { await model.requestQuote() }
                } label: {
                    if model.isQuoting { ProgressView() } else { Text("Ver el precio nuevo") }
                }
                .buttonStyle(.amistad(.primary, fullWidth: true))
                .disabled(!model.canQuote)
                Button("Cambiar personas") { model.editPeople() }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
            }
        }
    }

    private func total(_ cents: Int) -> some View {
        HStack(alignment: .lastTextBaseline) {
            Text("Total").textStyle(.heading).foregroundStyle(palette.ink)
            Spacer()
            Text(Fmt.money(cents)).textStyle(.display).foregroundStyle(palette.ink)
        }
    }

    // MARK: - Cobro

    @ViewBuilder
    private var charge: some View {
        if let quote = model.quote {
            VStack(alignment: .leading, spacing: Space.s16) {
                total(quote.totalCents)
                if quote.totalCents > 0 {
                    Picker("Forma de pago", selection: $model.method) {
                        ForEach(model.methodOptions, id: \.self) { method in
                            Text(BoxOfficeText.method(method)).tag(method)
                        }
                    }
                    .pickerStyle(.segmented)
                    if model.method == .terminal {
                        FieldBox(title: "Folio de la terminal", problem: model.fieldErrors["reference"]) {
                            TextField("Folio", text: $model.reference, prompt: Text("El del ticket de la terminal"))
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                        }
                    }
                }
                Button {
                    Task { await model.charge() }
                } label: {
                    if model.isCharging { ProgressView() } else { Text(model.chargeTitle) }
                }
                .buttonStyle(.amistad(.success, fullWidth: true))
                .disabled(model.isCharging)
                Button("Volver a la cotización") { model.backToQuote() }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(model.isCharging)
            }
        }
    }

    // MARK: - Vendido

    @ViewBuilder
    private var sold: some View {
        if let sale = model.sale {
            VStack(alignment: .leading, spacing: Space.s16) {
                Banner(soldText(sale))
                ForEach(sale.tickets) { ticket in
                    VStack(spacing: Space.s8) {
                        QRCodeImage(code: ticket.code, maxWidth: 220)
                        Text(ticketOwner(ticket, in: sale))
                            .textStyle(.callout)
                            .foregroundStyle(palette.inkMuted)
                    }
                    .frame(maxWidth: .infinity)
                }
                if canCheckIn {
                    Button("Marcar entrada ahora") { admit(sale.registration) }
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                }
                Button("Vender a otra persona") { model.startOver() }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
            }
        }
    }

    private func soldText(_ sale: BoxOfficeSale) -> String {
        let count = sale.registration.attendees.count
        let what = count == 1 ? "Registro listo" : "Registro listo: \(count) personas"
        guard let payment = sale.payment else { return "\(what), sin costo." }
        return "\(what). Se cobró \(Fmt.money(payment.amountCents)) en \(BoxOfficeText.method(payment.method).lowercased())."
    }

    private func ticketOwner(_ ticket: SoldTicket, in sale: BoxOfficeSale) -> String {
        guard let id = ticket.attendeeId, let person = sale.registration.attendees.first(where: { $0.id == id }) else {
            return "Boleto de todo el registro"
        }
        return "Pase de \(person.name)"
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).textStyle(.body).foregroundStyle(palette.ink).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? palette.brandText : palette.inkMuted)
            }
            .frame(maxWidth: .infinity, minHeight: Size.touchMin, alignment: .leading)
            .amistadCard(padding: Space.s14)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A quién se le pone la fecha de nacimiento, y desde qué fecha se empieza a elegir.
private struct BirthDateEdit: Identifiable {
    let id: Int
    let initial: Date

    /// Para empezar a elegir (no se manda si no se confirma): el 1 de enero de hace ocho años, a mediodía en la iglesia.
    static var defaultDate: Date {
        let year = CalendarDay(Date()).year - 8
        return CalendarDay(year: year, month: 1, day: 1).date ?? Date()
    }
}

/// Elegir la fecha de nacimiento: solo cuenta con «Listo».
private struct BirthDateSheet: View {
    @State private var date: Date
    private let done: (CalendarDay?) -> Void

    init(initial: Date, done: @escaping (CalendarDay?) -> Void) {
        _date = State(initialValue: initial)
        self.done = done
    }

    var body: some View {
        NavigationStack {
            DatePicker("Fecha de nacimiento", selection: $date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.locale, Fmt.locale)
                .padding(Space.s20)
                .navigationTitle("Fecha de nacimiento")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancelar") { done(nil) }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Listo") { done(CalendarDay(date)) }
                    }
                }
        }
    }
}

#Preview {
    NavigationStack {
        BoxOfficeScreen(model: .preview(), canCheckIn: true, admit: { _ in }, openRoster: { _ in })
    }
    .amistadTheme(.servidores, dark: true)
}
