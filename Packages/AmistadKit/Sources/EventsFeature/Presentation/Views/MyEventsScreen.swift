import AmistadCore
import AmistadDesign
import SwiftUI

/// Mis registros próximos, con la entrada a sus boletos.
public struct MyEventsScreen: View {
    @Environment(\.palette) private var palette
    @State private var model: MyEventsViewModel
    private let open: (MyRegistration) -> Void

    /// - Parameter open: se tocó un registro: lleva a sus boletos.
    public init(model: MyEventsViewModel, open: @escaping (MyRegistration) -> Void) {
        _model = State(initialValue: model)
        self.open = open
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s10) {
                if let rows = model.state.value {
                    ForEach(rows) { row in
                        Button {
                            open(row.registration)
                        } label: {
                            HStack(spacing: Space.s12) {
                                if let month = row.month {
                                    DateTile(month: month, day: row.day)
                                }
                                VStack(alignment: .leading, spacing: Space.s4) {
                                    Text(row.title)
                                        .textStyle(.bodyStrong)
                                        .foregroundStyle(palette.ink)
                                        .multilineTextAlignment(.leading)
                                    if let badge = row.badge {
                                        StatusTag(badge.text, tone: badge.tone.statusTone)
                                    }
                                }
                                Spacer(minLength: 0)
                                RowChevron()
                            }
                            .amistadCard()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    ContentUnavailableView("Todavía no tienes eventos", systemImage: "ticket")
                }
            }
            .padding(.horizontal, Space.s20)
            .padding(.vertical, Space.s16)
        }
        .background(palette.bg)
        .navigationTitle("Mis eventos")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension MyEventRow.Badge.Tone {
    var statusTone: StatusTag.Tone {
        switch self {
        case .neutral: return .neutral
        case .success: return .success
        case .warning: return .warning
        }
    }
}

#Preview("Mis eventos") {
    NavigationStack {
        MyEventsScreen(model: MyEventsViewModel(registrations: { MyRegistration.samples }), open: { _ in })
    }
}

#Preview("Sin eventos") {
    NavigationStack {
        MyEventsScreen(model: MyEventsViewModel(registrations: { [] }), open: { _ in })
    }
}
