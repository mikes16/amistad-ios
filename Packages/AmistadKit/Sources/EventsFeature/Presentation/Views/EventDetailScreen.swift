import AmistadCore
import AmistadDesign
import SwiftUI

/// El detalle de un evento: cuándo, dónde, de qué se trata y los bloques que pide el evento, en su orden.
///
/// La parte de registro (precio, cupo, «Registrarme» o «Ya estás registrado») no es de Eventos: es un hueco
/// al pie que la app llena con piezas del registro, con el evento completo ya cargado.
public struct EventDetailScreen<Registration: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL
    @State private var model: EventDetailViewModel
    /// Lo que se está agregando al calendario.
    @State private var calendarEntry: CalendarEntry?
    /// «Agendar» con varias funciones: se pregunta cuál.
    @State private var choosesFunction = false
    private let registration: (Event) -> Registration

    /// - Parameter registration: la barra de registro del evento, al pie; la arma la app.
    public init(model: EventDetailViewModel, @ViewBuilder registration: @escaping (Event) -> Registration) {
        _model = State(initialValue: model)
        self.registration = registration
    }

    public var body: some View {
        content
            .background(palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.load() }
            .safeAreaInset(edge: .bottom) {
                if let event = model.event {
                    registration(event)
                }
            }
            .sheet(item: $calendarEntry) { entry in
                AddToCalendarSheet(entry: entry, done: { calendarEntry = nil })
                    .ignoresSafeArea()
            }
            .confirmationDialog("¿Qué función agendas?", isPresented: $choosesFunction, titleVisibility: .visible) {
                ForEach(model.calendarEntries) { entry in
                    Button(entry.choice) { calendarEntry = entry }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading, .empty:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ListStatus(isLoading: false, errorTitle: error.title, errorMessage: error.message, errorSymbol: error.symbol, emptyTitle: "", emptySymbol: "calendar") {
                Task { await model.load() }
            }
        case .loaded(let detail):
            ScrollView {
                page(detail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.s20)
            }
            .refreshable { await model.load() }
        }
    }

    private func page(_ detail: EventDetail) -> some View {
        VStack(alignment: .leading, spacing: Space.s14) {
            if let image = detail.imageURL {
                palette.media
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        AsyncImage(url: image) { loaded in
                            loaded.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous))
            }

            VStack(alignment: .leading, spacing: Space.s6) {
                Text(detail.overline)
                    .overlineStyle()
                    .foregroundStyle(palette.inkMuted)
                Text(detail.title)
                    .textStyle(.titleMd)
                    .foregroundStyle(palette.ink)
                if detail.isCancelled {
                    StatusTag("Cancelado", tone: .warning)
                }
            }

            whenAndWhere(detail)

            if let error = model.detailError {
                VStack(alignment: .leading, spacing: Space.s8) {
                    Banner(Sentences.join("No pudimos cargar todo el evento.", error.message), tone: .warning)
                    Button("Reintentar") {
                        Task { await model.load() }
                    }
                    .buttonStyle(.amistad(.outline, height: .medium))
                }
            }

            if let about = detail.about {
                Text(about)
                    .textStyle(.body)
                    .foregroundStyle(palette.ink)
            }

            ForEach(detail.blocks) { block in
                VStack(alignment: .leading, spacing: Space.s8) {
                    SectionHeader(block.title)
                    self.block(block)
                }
            }
        }
    }

    private func whenAndWhere(_ detail: EventDetail) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(detail.days) { day in
                ListRow(title: day.title, subtitle: Self.subtitle(of: day)) {
                    Image(systemName: "calendar")
                        .foregroundStyle(palette.inkMuted)
                } trailing: {
                    EmptyView()
                }
                .padding(.vertical, Space.s6)
            }
            if !model.calendarEntries.isEmpty {
                Button {
                    let entries = model.calendarEntries
                    if entries.count == 1 {
                        calendarEntry = entries.first
                    } else {
                        choosesFunction = true
                    }
                } label: {
                    LinkLabel("Agendar")
                }
                .padding(.bottom, Space.s6)
            }
            if let place = detail.place {
                ListRow(title: place.title, subtitle: place.subtitle) {
                    Image(systemName: "mappin.and.ellipse")
                        .foregroundStyle(palette.inkMuted)
                } trailing: {
                    EmptyView()
                }
                .padding(.vertical, Space.s6)
                if let maps = place.mapsURL {
                    Button {
                        openURL(maps)
                    } label: {
                        LinkLabel("Cómo llegar")
                    }
                }
            }
        }
        .amistadCard(padding: Space.s14)
    }

    /// El horario y la nota de un día, en dos renglones; `nil` si no trae ninguno.
    private static func subtitle(of day: EventDetail.Line) -> String? {
        let lines = [day.subtitle, day.note].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    @ViewBuilder
    private func block(_ block: EventDetail.Block) -> some View {
        switch block {
        case .agenda(let days):
            VStack(alignment: .leading, spacing: Space.s10) {
                ForEach(days) { day in
                    VStack(alignment: .leading, spacing: Space.s8) {
                        if let title = day.title {
                            Text(title)
                                .textStyle(.bodyStrong)
                                .foregroundStyle(palette.ink)
                        }
                        ForEach(day.items) { item in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s12) {
                                Text(item.time ?? "—")
                                    .textStyle(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(palette.inkMuted)
                                    .frame(width: 72, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .textStyle(.body)
                                        .foregroundStyle(palette.ink)
                                    if let detail = item.detail {
                                        Text(detail)
                                            .textStyle(.caption)
                                            .foregroundStyle(palette.inkMuted)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .amistadCard(padding: Space.s14)
                }
            }
        case .guests(let guests):
            VStack(spacing: 0) {
                ForEach(guests) { guest in
                    ListRow(title: guest.name, subtitle: guest.from) {
                        Avatar(name: guest.name)
                    } trailing: {
                        EmptyView()
                    }
                    .padding(.vertical, Space.s6)
                }
            }
            .amistadCard(padding: Space.s14)
        case .included(let lines):
            VStack(alignment: .leading, spacing: Space.s10) {
                ForEach(lines, id: \.self) { line in
                    Label {
                        Text(line)
                            .textStyle(.body)
                            .foregroundStyle(palette.ink)
                    } icon: {
                        Image(systemName: "checkmark")
                            .foregroundStyle(palette.brandText)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .amistadCard(padding: Space.s14)
        case .sessions(let sessions):
            VStack(spacing: 0) {
                ForEach(sessions) { session in
                    ListRow(title: session.title, subtitle: session.subtitle) {
                        Image(systemName: "clock")
                            .foregroundStyle(palette.inkMuted)
                    } trailing: {
                        StatusTag(session.availability.text, tone: session.availability.tone.statusTone)
                    }
                    .padding(.vertical, Space.s6)
                }
            }
            .amistadCard(padding: Space.s14)
        }
    }
}

public extension EventDetailScreen where Registration == EmptyView {
    /// Sin parte de registro.
    init(model: EventDetailViewModel) {
        self.init(model: model) { _ in EmptyView() }
    }
}

private extension EventDetail.Tag.Tone {
    var statusTone: StatusTag.Tone {
        switch self {
        case .neutral: return .neutral
        case .success: return .success
        case .warning: return .warning
        }
    }
}

#Preview("Congreso") {
    NavigationStack {
        EventDetailScreen(model: .preview(.retreat))
    }
}

#Preview("Funciones") {
    NavigationStack {
        EventDetailScreen(model: .preview(.play))
    }
}

#Preview("Sin conexión") {
    NavigationStack {
        EventDetailScreen(model: .preview(.retreat, scenario: .offline))
    }
}
