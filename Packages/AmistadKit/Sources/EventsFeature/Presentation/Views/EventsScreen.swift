import AmistadCore
import AmistadDesign
import SwiftUI

/// Los eventos que vienen, del más próximo al más lejano.
public struct EventsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: EventsViewModel
    private let open: (EventCard) -> Void

    /// - Parameter open: se tocó un evento.
    public init(model: EventsViewModel, open: @escaping (EventCard) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                if let list = model.state.value {
                    ForEach(list.items) { event in
                        Button {
                            open(event)
                        } label: {
                            EventRow(
                                month: event.monthLabel,
                                day: String(event.startsOn.day),
                                overline: event.category.name.localized,
                                title: event.title.localized,
                                detail: event.dayLine,
                                warning: event.status == .cancelled ? "Cancelado" : nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    if model.hasMore {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .task { await model.loadMore() }
                    }
                } else {
                    ListStatus(
                        isLoading: model.state.isLoading,
                        errorTitle: model.state.error?.title,
                        errorMessage: model.state.error?.message,
                        errorSymbol: model.state.error?.symbol,
                        emptyTitle: "No hay eventos próximos",
                        emptySymbol: "calendar",
                        retry: { Task { await model.load() } }
                    )
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Eventos")
        .refreshable { await model.load() }
        .task { await model.load() }
    }
}

#Preview("Eventos") {
    NavigationStack {
        EventsScreen(model: .preview(), open: { _ in })
    }
}

#Preview("Vacío") {
    NavigationStack {
        EventsScreen(model: .preview(.empty), open: { _ in })
    }
}

#Preview("Con error") {
    NavigationStack {
        EventsScreen(model: .preview(.offline), open: { _ in })
    }
}
