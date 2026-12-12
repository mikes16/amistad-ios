import AmistadCore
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

/// Un icono del juego en un círculo. Ver la ficha `IconButton`.
///
/// - `.tile`: el círculo lleno de 44 pt (`surface-tile`) con el icono en `ink`, para los datos de un grupo. Crece con
///   la letra.
/// - `.ring`: un aro alrededor del icono, del color de quien lo usa y del tamaño de un icono junto al texto: lo que
///   dibujaba `plus.circle` en las filas «Agregar…». El inventario del juego pone ese círculo en la fila y no en el
///   icono (`mas` no lo lleva).
public struct IconCircle: View {
    public enum Style: Sendable {
        case tile, ring
    }

    @Environment(\.palette) private var palette
    @Environment(\.iconTextSize) private var textSize
    /// El círculo crece con el tamaño de letra, y el icono con él.
    @ScaledMetric(relativeTo: .body) private var diameter: CGFloat = Size.touchMin
    /// La letra del cuerpo, cuando no hay un estilo de texto alrededor (como `IconImage`).
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    private let icon: AmistadIcon
    private let style: Style
    private let floating: Bool

    public init(_ icon: AmistadIcon, style: Style = .tile, floating: Bool = false) {
        self.icon = icon
        self.style = style
        self.floating = floating
    }

    public var body: some View {
        switch style {
        case .tile:
            // 24: lo que ocupaba el símbolo del sistema de 17 pt (1.4 veces la letra), y crece igual que él.
            IconImage(icon, size: .system(.body))
                .foregroundStyle(palette.ink)
                .frame(width: diameter, height: diameter)
                .background(floating ? palette.surface : palette.surfaceTile, in: Circle())
                .shadow(color: .black.opacity(floating ? 0.2 : 0), radius: 2, y: 1)
        case .ring:
            ring
        }
    }

    /// Ocupa lo que un icono junto al texto (`IconSize.text`). El aro mide por fuera lo que el de `elegir` en ese
    /// cuadro (el círculo de 18 con su trazo: 19.75 de 24) y deja 1.5 de aire al icono: el más mide 15.75 con sus
    /// remates, así que el aro, por fuera, mide 22.25 unidades del icono. El aro y el icono llevan el mismo trazo.
    private var ring: some View {
        let side = ((textSize ?? bodySize) * IconSize.textRatio).rounded()
        let outer = side * 19.75 / 24
        let unit = outer / 22.25
        return ZStack {
            Circle()
                .strokeBorder(lineWidth: 1.75 * unit)
                .frame(width: outer, height: outer)
            IconImage(icon, size: .fixed(24 * unit))
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
