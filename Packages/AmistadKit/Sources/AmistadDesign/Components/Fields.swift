import SwiftUI

/// Un campo del formulario: su nombre arriba, la caja de 52 pt y, debajo, lo que está mal o la ayuda.
/// Ver las fichas `TextField` y `PickerField`.
public struct FieldBox<Field: View>: View {
    @Environment(\.palette) private var palette
    private let title: String
    private let isOptional: Bool
    private let help: String?
    private let problem: String?
    private let field: () -> Field

    public init(
        title: String,
        isOptional: Bool = false,
        help: String? = nil,
        problem: String?,
        @ViewBuilder field: @escaping () -> Field
    ) {
        self.title = title
        self.isOptional = isOptional
        self.help = help
        self.problem = problem
        self.field = field
    }

    public var body: some View {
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
