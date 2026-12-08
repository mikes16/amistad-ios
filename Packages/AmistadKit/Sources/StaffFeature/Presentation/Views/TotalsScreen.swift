import AmistadCore
import AmistadDesign
import SwiftUI

/// Los totales de un evento: inscritos, llegadas y las que faltan, gafetes y pulseras, pagos por forma de pago y lo
/// que falta por cobrar, por función (o por día) y en total. De cuándo son, y por qué permiso se ven.
public struct TotalsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: TotalsViewModel

    public init(model: TotalsViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s16) {
                Text("Totales")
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
                    content
                }
            }
            .padding(Space.s20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(palette.bg)
        .navigationTitle("Totales")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
        .task { await model.load() }
        .task { await model.keepFresh() }
    }

    @ViewBuilder
    private var content: some View {
        let rows = model.rows
        if rows.isEmpty {
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity)
            }
        } else {
            if rows.count > 1 {
                Picker("Función o día", selection: Binding(get: { model.current?.id ?? "" }, set: { model.selected = $0 })) {
                    ForEach(rows) { row in
                        Text(row.short).tag(row.id)
                    }
                }
                .pickerStyle(.segmented)
            }
            if let row = model.current {
                figures(row)
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 2) {
                    if let updated = model.updated(at: context.date) {
                        Text(updated)
                    }
                    Text(model.scope)
                }
                .textStyle(.caption)
                .foregroundStyle(palette.inkMuted)
            }
        }
    }

    private func figures(_ row: TotalsViewModel.Row) -> some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            Text(row.title)
                .textStyle(.heading)
                .foregroundStyle(palette.ink)
            HStack(spacing: Space.s8) {
                figure("Inscritos", row.registered)
                figure(row.arrivedTitle, row.arrived)
                figure("Faltan", row.missing)
            }
            ProgressView(value: row.arrivedShare)
                .tint(palette.brand)
                .accessibilityLabel("Llegaron \(row.arrived) de \(row.registered)")
            if !row.credentials.isEmpty {
                VStack(alignment: .leading, spacing: Space.s4) {
                    ForEach(row.credentials, id: \.self) { line in
                        Text(line).textStyle(.body).foregroundStyle(palette.ink)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .amistadCard(padding: Space.s14)
            }
            VStack(alignment: .leading, spacing: Space.s8) {
                Text("Pagos")
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                if row.payments.isEmpty {
                    Text("Sin pagos todavía.").textStyle(.callout).foregroundStyle(palette.inkMuted)
                }
                ForEach(row.payments, id: \.title) { line in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.title).textStyle(.bodyStrong).foregroundStyle(palette.ink)
                            Text(line.detail).textStyle(.caption).foregroundStyle(palette.inkMuted)
                        }
                        Spacer()
                        Text(line.amount).textStyle(.bodyStrong).foregroundStyle(palette.ink).monospacedDigit()
                    }
                }
                if let pending = row.pending {
                    StatusTag(pending, tone: .warning)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .amistadCard(padding: Space.s14)
        }
    }

    private func figure(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            Text(title).textStyle(.caption).foregroundStyle(palette.inkMuted)
            Text("\(value)").textStyle(.titleMd).foregroundStyle(palette.ink).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .amistadCard(padding: Space.s12)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack {
        TotalsScreen(model: .preview())
    }
    .amistadTheme(.servidores, dark: true)
}
