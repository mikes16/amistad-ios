import AmistadCore
import AmistadDesign
import SwiftUI

/// Cobrar lo que le falta a un registro: cuánto falta, todo o una parte, efectivo o terminal con folio. Con un cobro
/// sin respuesta solo se puede «Revisar» (o «Salir sin revisar», confirmado). Al quedar pagado, `done(true)`: desde el
/// escáner, se regresa a marcar la entrada.
public struct CollectPaymentScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: CollectPaymentViewModel
    @State private var isConfirmingLeave = false
    private let fromScan: Bool
    private let done: (Bool) -> Void

    /// - Parameters:
    ///   - fromScan: se abrió desde «Falta pagar» del escáner: al quedar pagado, se ofrece marcar la entrada.
    ///   - done: se cierra; `true` si quedó pagado.
    public init(model: CollectPaymentViewModel, fromScan: Bool = false, done: @escaping (Bool) -> Void) {
        _model = State(initialValue: model)
        self.fromScan = fromScan
        self.done = done
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s16) {
                Text("Cobrar · \(model.people)")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(model.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if let notice = model.closedNotice {
                    Banner(notice, tone: .warning)
                    Button("Cerrar") { done(false) }
                        .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                } else if let summary = model.summary {
                    result(summary)
                } else if model.unknownOutcome {
                    unknown
                } else {
                    form
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Cobrar")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.isSending || model.unknownOutcome)
        .interactiveDismissDisabled(model.isSending || model.unknownOutcome)
        .confirmationDialog("¿Salir sin revisar?", isPresented: $isConfirmingLeave, titleVisibility: .visible) {
            Button("Salir sin revisar", role: .destructive) {
                model.abandonUnknown()
                done(false)
            }
        } message: {
            Text("No sabremos si se cobró. Antes de cobrar otra vez, revisa en Totales o con Coordinación si quedó registrado.")
        }
    }

    @ViewBuilder
    private var form: some View {
        if let problem = model.problem {
            Banner(problem, tone: .warning)
        }
        HStack(alignment: .lastTextBaseline) {
            Text("Falta pagar").textStyle(.heading).foregroundStyle(palette.ink)
            Spacer()
            Text(Fmt.money(model.balanceDueCents)).textStyle(.display).foregroundStyle(palette.ink)
        }
        if model.offersPartial {
            Toggle("Cobrar solo una parte", isOn: $model.partial)
                .tint(palette.brand)
            if model.partial {
                FieldBox(
                    title: "Monto en pesos",
                    help: "Solo si el registro tiene una fecha límite de pago por delante.",
                    problem: model.fieldErrors["amount"]
                ) {
                    TextField("Monto", text: $model.amountText, prompt: Text("250.00"))
                        .keyboardType(.decimalPad)
                }
            }
        }
        Picker("Forma de pago", selection: $model.method) {
            Text(BoxOfficeText.method(.cash)).tag(PaymentMethod.cash)
            Text(BoxOfficeText.method(.terminal)).tag(PaymentMethod.terminal)
        }
        .pickerStyle(.segmented)
        if model.method == .terminal {
            FieldBox(title: "Folio de la terminal", problem: model.fieldErrors["reference"]) {
                TextField("Folio", text: $model.reference, prompt: Text("El del ticket de la terminal"))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
        if model.cannotPay {
            Button("Cerrar") { done(false) }
                .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
        } else {
            Button {
                Task { await model.pay() }
            } label: {
                if model.isSending { ProgressView() } else { Text(model.chargeTitle) }
            }
            .buttonStyle(.amistad(.success, fullWidth: true))
            .disabled(model.isSending)
        }
    }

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

    private func result(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            StatusTag(model.isPaid ? "Pagado" : "Pago parcial", tone: model.isPaid ? .success : .warning)
            Text(summary)
                .textStyle(.body)
                .foregroundStyle(palette.ink)
            if fromScan, model.isPaid {
                Button("Marcar entrada") { done(true) }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
            } else {
                Button("Listo") { done(model.isPaid) }
                    .buttonStyle(.amistad(.primary, fullWidth: true))
            }
        }
    }
}

#Preview {
    NavigationStack {
        CollectPaymentScreen(model: .preview(), done: { _ in })
    }
    .amistadTheme(.servidores, dark: true)
}
