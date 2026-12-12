import AmistadCore
import SwiftUI

/// Título de una sección con un enlace opcional a la lista completa. Ver la ficha `SectionHeader`.
public struct SectionHeader<Trailing: View>: View {
    @Environment(\.palette) private var palette
    private let title: String
    private let trailing: Trailing

    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Space.s12) {
            Text(title)
                .textStyle(.heading)
                .foregroundStyle(palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: Size.touchMin)
    }
}

public extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// Estante horizontal que se sale por el borde derecho. Va de orilla a orilla: no le pongas margen lateral.
/// Ver la ficha `Shelf`.
public struct Shelf<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content

    public init(spacing: CGFloat = Space.s12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) {
                content
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, Space.s20, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
    }
}

private struct CardModifier: ViewModifier {
    @Environment(\.palette) private var palette
    let padding: CGFloat
    let radius: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 1)
            }
    }
}

public extension View {
    /// Superficie con borde que agrupa lo que pertenece a una misma cosa. Ver la ficha `Card`.
    func amistadCard(padding: CGFloat = Space.s16, radius: CGFloat = Radius.xl) -> some View {
        modifier(CardModifier(padding: padding, radius: radius))
    }
}

/// Chevron al final de una fila o tarjeta: significa que lleva a otra pantalla.
public struct RowChevron: View {
    @Environment(\.palette) private var palette

    public init() {}

    public var body: some View {
        // 20, fijo: el galón mide 10 de alto, como el del sistema de 13 pt seminegrita que reemplaza.
        IconImage(.chevronRight, size: .fixed(20))
            .foregroundStyle(palette.inkMuted)
            .accessibilityHidden(true)
    }
}

/// Fila con algo a la izquierda, hasta dos líneas de texto y algo a la derecha. Ver la ficha `ListRow`.
public struct ListRow<Leading: View, Trailing: View>: View {
    @Environment(\.palette) private var palette
    private let title: String
    private let subtitle: String?
    private let leading: Leading
    private let trailing: Trailing

    public init(
        title: String,
        subtitle: String? = nil,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Space.s12) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .textStyle(.bodyStrong)
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                if let subtitle {
                    Text(subtitle)
                        .textStyle(.caption)
                        .foregroundStyle(palette.inkMuted)
                        .multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: Size.touchMin)
        .contentShape(Rectangle())
    }
}
