import AmistadCore
import AmistadDesign
import SwiftUI

/// Cobrar lo que le falta a un registro: cuánto falta, todo o una parte, efectivo o terminal con folio. Con un cobro sin
/// confirmar en el evento (de esta pantalla o de otra) solo se ve ese cobro, con «Revisar»; salir no lo olvida. Siempre
/// hay salida, salvo con un cobro en camino. Al quedar pagado, `done(true)`: desde el escáner, se regresa a marcar la
/// entrada.
public struct CollectPaymentScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: CollectPaymentViewModel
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
                if let notice = model.notice {
                    Banner(notice)
                }
                if let notice = model.closedNotice {
                    Banner(notice, tone: .warning)
                    if let pending = model.pending {
                        pendingView(pending)
                    } else {
                        Button("Cerrar") { done(false) }
                            .buttonStyle(.amistad(.outline, height: .medium, fullWidth: true))
                    }
                } else if let sale = model.resolvedSale {
                    // La venta sin confirmar que se resolvió aquí: lo vendido, y luego sigue el cobro de este registro.
                    SoldSaleView(sale: sale)
                    Button("Seguir con el cobro") { model.closeResolvedSale() }
                        .buttonStyle(.amistad(.primary, fullWidth: true))
                } else if let summary = model.summary {
                    result(summary)
                } else if let pending = model.pending {
                    pendingView(pending)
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
        .navigationBarBackButtonHidden(!model.canLeave)
        .interactiveDismissDisabled(!model.canLeave)
        .task { await model.open() }
    }

    private func pendingView(_ pending: PendingCharges.State) -> some View {
        PendingChargeView(
            state: pending,
            isSending: model.isCharging,
            message: model.pendingProblem,
            review: { Task { await model.review() } },
            discard: { Task { await model.discardPending() } },
            retryRead: { Task { await model.retryRead() } },
            leave: { done(false) }
        )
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
        if let figures = model.figures {
            Text(figures).textStyle(.callout).foregroundStyle(palette.inkMuted)
        }
        if model.noDoorMethods {
            Banner(BoxOfficeText.noDoorMethods, tone: .warning)
        }
        if model.offersPartial {
            Toggle("Cobrar solo una parte", isOn: $model.partial)
                .amistadSwitch()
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
        if !model.methods.isEmpty {
            Picker("Forma de pago", selection: $model.method) {
                ForEach(model.methods, id: \.self) { method in
                    Text(BoxOfficeText.method(method)).tag(method)
                }
            }
            .pickerStyle(.segmented)
        }
        if model.method == .terminal, model.methods.contains(.terminal) {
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
                if model.isCharging { ProgressView() } else { Text(model.chargeTitle) }
            }
            .buttonStyle(.amistad(.success, fullWidth: true))
            .disabled(model.isCharging)
        }
    }

    private func result(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s16) {
            StatusTag(model.resultTitle, tone: model.isPaid || model.limitedCharge || model.recorded?.limited == true ? .success : .warning)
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
