import SwiftUI

/// Botón de píldora del design system. Ver la ficha `Button`.
public struct AmistadButtonStyle: ButtonStyle {
    public enum Kind: Sendable {
        /// La única acción principal de la pantalla.
        case primary
        /// Acción secundaria junto a una principal.
        case tonal
        /// Acción corta dentro de una fila («Invitar»).
        case tint
        /// Solo «Ver en vivo».
        case accent
        /// Acción principal en Servidores.
        case inverse
        /// Confirmar una llegada o una entrega en Servidores.
        case success
        /// Salida neutra («Ahora no»).
        case outline
    }

    public enum Height: Sendable {
        case large, medium, small

        var value: CGFloat {
            switch self {
            case .large: return Size.buttonHeight
            case .medium: return Size.buttonHeightMd
            case .small: return Size.touchMin
            }
        }
    }

    let kind: Kind
    let height: Height
    let fullWidth: Bool

    public init(_ kind: Kind = .primary, height: Height = .large, fullWidth: Bool = false) {
        self.kind = kind
        self.height = height
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        AmistadButtonBody(configuration: configuration, kind: kind, height: height, fullWidth: fullWidth)
    }
}

private struct AmistadButtonBody: View {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled

    let configuration: ButtonStyleConfiguration
    let kind: AmistadButtonStyle.Kind
    let height: AmistadButtonStyle.Height
    let fullWidth: Bool

    var body: some View {
        // Con letra grande el texto crece en más renglones y el botón con él: nunca se corta.
        configuration.label
            .textStyle(height == .small ? .label : .button)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(labelColor)
            .padding(.horizontal, height == .small ? 18 : Space.s20)
            .padding(.vertical, Space.s8)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: height.value)
            .background(fillColor, in: Capsule())
            .overlay {
                if kind == .outline {
                    Capsule().strokeBorder(palette.borderStrong, lineWidth: 1)
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
    }

    private var fillColor: Color {
        guard isEnabled else { return palette.border }
        switch kind {
        case .primary: return palette.brand
        case .tonal: return palette.surfaceTile
        case .tint: return palette.brandTint
        case .accent: return palette.accent
        case .inverse: return palette.inverse
        case .success: return palette.success
        case .outline: return palette.surface
        }
    }

    private var labelColor: Color {
        guard isEnabled else { return palette.inkMuted }
        switch kind {
        case .primary, .success: return palette.onBrand
        case .tonal, .outline: return palette.ink
        case .tint: return palette.brandText
        case .accent: return palette.onAccent
        case .inverse: return palette.onInverse
        }
    }
}

public extension ButtonStyle where Self == AmistadButtonStyle {
    /// `.buttonStyle(.amistad(.primary, fullWidth: true))`
    static func amistad(
        _ kind: AmistadButtonStyle.Kind = .primary,
        height: AmistadButtonStyle.Height = .large,
        fullWidth: Bool = false
    ) -> AmistadButtonStyle {
        AmistadButtonStyle(kind, height: height, fullWidth: fullWidth)
    }
}

/// Texto de enlace («Ver todos», «Editar») con 44 pt de alto para el dedo. Va dentro de un `Button` o `NavigationLink`.
public struct LinkLabel: View {
    @Environment(\.palette) private var palette
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title)
            .textStyle(.label)
            .foregroundStyle(palette.brandText)
            .frame(minHeight: Size.touchMin)
            .contentShape(Rectangle())
    }
}

/// Círculo de 44 pt con un icono del sistema. Ver la ficha `IconButton`.
public struct IconCircle: View {
    @Environment(\.palette) private var palette
    /// El icono y el círculo crecen con el tamaño de letra.
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = Size.touchMin
    private let systemName: String
    private let floating: Bool

    public init(systemName: String, floating: Bool = false) {
        self.systemName = systemName
        self.floating = floating
    }

    public var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(palette.ink)
            .frame(width: diameter, height: diameter)
            .background(floating ? palette.surface : palette.surfaceTile, in: Circle())
            .shadow(color: .black.opacity(floating ? 0.2 : 0), radius: 2, y: 1)
    }
}
