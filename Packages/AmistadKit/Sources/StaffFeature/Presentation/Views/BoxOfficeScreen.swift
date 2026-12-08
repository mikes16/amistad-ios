import AmistadCore
import AmistadDesign
import SwiftUI

/// Vender en puerta, en tres pasos: quiénes, la cotización y el cobro. Con un cobro sin respuesta no se puede salir
/// ni cambiar nada: solo «Revisar» (o «Salir sin revisar», confirmado). Al vender: los boletos con su código (solo
/// aquí), «Marcar entrada ahora» (con Entrada) y «Vender a otra persona».
public struct BoxOfficeScreen: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var model: BoxOfficeViewModel
    @State private var isConfirmingLeave = false
    private let canCheckIn: Bool
    private let admit: (RosterRegistration) -> Void
    private let openRoster: () -> Void

    /// - Parameters:
    ///   - canCheckIn: tengo Entrada: se ofrece marcar la entrada de lo vendido.
    ///   - admit: «Marcar entrada ahora» con el registro vendido (en el escáner).
    ///   - openRoster: buscar en la lista (alguien ya tiene lugar).
    public init(
        model: BoxOfficeViewModel,
        canCheckIn: Bool,
        admit: @escaping (RosterRegistration) -> Void,
        openRoster: @escaping () -> Void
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
                if let notice = model.closedNotice {
                    Banner(notice, tone: .warning)
                } else {
                    if let problem = model.problem {
                        Banner(problem, tone: .warning)
                    }
                    if model.unknownOutcome {
                        unknown
                    } else {
                        switch model.step {
                        case .people: people
                        case .quote: quote
                        case .charge: charge
                        case .sold: sold
                        }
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
        .confirmationDialog("¿Salir sin revisar?", isPresented: $isConfirmingLeave, titleVisibility: .visible) {
            Button("Salir sin revisar", role: .destructive) {
                model.abandonUnknown()
                dismiss()
            }
        } message: {
            Text("No sabremos si se cobró. Antes de cobrar otra vez, revisa en Totales o con Coordinación si quedó registrado.")
        }
    }

    // MARK: - Quiénes

    private var people: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            if model.needsSession {
                VStack(alignment: .leading, spacing: Space.s8) {
                    Text("Función")
                        .textStyle(.label)
                        .foregroundStyle(palette.ink)
                    ForEach(model.sessionOptions) { session in
                        choice(StaffText.session(session), selected: model.sessionId == session.id) { model.sessionId = session.id }
                    }
                    if let problem = model.fieldErrors["sessionId"] {
                        Text(problem).textStyle(.caption).foregroundStyle(palette.warningText)
                    }
                }
            }
            ForEach(Array(model.people.enumerated()), id: \.element.id) { index, person in
                personCard(index: index, person: person)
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
            Button("Buscar en la lista", action: openRoster)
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

    private func personCard(index: Int, person: BoxOfficeViewModel.PersonDraft) -> some View {
        VStack(alignment: .leading, spacing: Space.s12) {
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
                TextField("Nombre completo", text: $model.people[index].name, prompt: Text("Nombre y apellido"))
                    .textContentType(.name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }
            FieldBox(title: "Celular", isOptional: true, problem: model.fieldErrors["phone.\(index)"]) {
                TextField("Celular", text: $model.people[index].phone, prompt: Text("10 dígitos"))
                    .keyboardType(.phonePad)
                    .textContentType(.telephoneNumber)
            }
            Toggle("Dar fecha de nacimiento (precio de niño)", isOn: $model.people[index].hasBirthDate)
                .textStyle(.callout)
                .tint(palette.brand)
            if person.hasBirthDate {
                DatePicker("Fecha de nacimiento", selection: $model.people[index].birthDate, in: ...Date(), displayedComponents: .date)
                    .environment(\.locale, Fmt.locale)
                if let problem = model.fieldErrors["birthDate.\(index)"] {
                    Text(problem).textStyle(.caption).foregroundStyle(palette.warningText)
                }
            }
        }
        .amistadCard()
        .disabled(!model.canEdit)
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
                    if model.isSending { ProgressView() } else { Text(model.chargeTitle) }
                }
                .buttonStyle(.amistad(.success, fullWidth: true))
                .disabled(model.isSending)
                Button("Volver a la cotización") { model.backToQuote() }
                    .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    .disabled(model.isSending)
            }
        }
    }

    // MARK: - Sin respuesta

    private var unknown: some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            Banner(BoxOfficeText.unknown, tone: .warning)
            Button {
                Task { await model.review() }
            } label: {
                if model.isSending { ProgressView() } else { Text("Revisar") }
            }
            .buttonStyle(.amistad(.primary, fullWidth: true))
            .disabled(model.isSending)
            Button("Salir sin revisar", role: .destructive) { isConfirmingLeave = true }
                .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                .disabled(model.isSending)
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

#Preview {
    NavigationStack {
        BoxOfficeScreen(model: .preview(), canCheckIn: true, admit: { _ in }, openRoster: {})
    }
    .amistadTheme(.servidores, dark: true)
}
