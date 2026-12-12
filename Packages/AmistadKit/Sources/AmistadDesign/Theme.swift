import SwiftUI

// MARK: - Tema en el entorno

private struct PaletteKey: EnvironmentKey {
    static let defaultValue: Palette = .amistad
}

public extension EnvironmentValues {
    /// Colores del tema activo. Cada app lo fija una vez en su raíz con `.amistadTheme(_:)`.
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

public extension View {
    /// Un interruptor (`Toggle`) con su color de encendido (`switch-on`), el mismo en los dos temas: el tinte de Servidores
    /// es claro y dejaría la perilla blanca sin contraste. Todo `Toggle` lo usa.
    func amistadSwitch() -> some View {
        modifier(SwitchTint())
    }

    /// Fija el tema para toda la jerarquía: colores, tinte de los controles del sistema y esquema claro u oscuro.
    func amistadTheme(_ palette: Palette, dark: Bool = false) -> some View {
        environment(\.palette, palette)
            .tint(palette.tint)
            .preferredColorScheme(dark ? .dark : .light)
    }
}

// MARK: - Tipografía

/// Un estilo de texto del design system. Los valores viven en `Tokens.generated.swift`.
public struct TextStyle: Sendable {
    public enum Family: Sendable {
        case sans, display, mono
    }

    public let family: Family
    public let size: CGFloat
    public let weight: Font.Weight
    /// Interlineado como múltiplo del tamaño.
    public let lineHeight: CGFloat
    /// Espaciado entre letras en em.
    public let tracking: CGFloat
    /// Estilo del sistema con el que crece al cambiar el tamaño de texto del teléfono.
    public let relativeTo: Font.TextStyle

    public init(family: Family, size: CGFloat, weight: Font.Weight, lineHeight: CGFloat, tracking: CGFloat, relativeTo: Font.TextStyle) {
        self.family = family
        self.size = size
        self.weight = weight
        self.lineHeight = lineHeight
        self.tracking = tracking
        self.relativeTo = relativeTo
    }

    /// Por ahora usa las fuentes del sistema. Al empaquetar Inter, Inter Tight y JetBrains Mono
    /// solo cambia esta función: el resto de la app pide estilos, no fuentes.
    func font(size: CGFloat) -> Font {
        switch family {
        case .sans, .display:
            return .system(size: size, weight: weight, design: .default)
        case .mono:
            return .system(size: size, weight: weight, design: .monospaced)
        }
    }
}

private struct TextStyleModifier: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let style: TextStyle

    init(style: TextStyle) {
        self.style = style
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.relativeTo)
    }

    func body(content: Content) -> some View {
        content
            .font(style.font(size: size))
            .tracking(style.tracking * size)
            .lineSpacing(max(0, (style.lineHeight - 1.2) * size))
            // Un icono dentro sigue a esta letra, como un símbolo del sistema seguía a la fuente (`IconImage`).
            .environment(\.iconTextSize, size)
    }
}

public extension View {
    /// Aplica un estilo de texto del design system; el tamaño sigue el ajuste de texto del teléfono.
    func textStyle(_ style: TextStyle) -> some View {
        modifier(TextStyleModifier(style: style))
    }

    /// Etiqueta en mono y mayúsculas sobre un título: categoría, fecha, paso.
    func overlineStyle() -> some View {
        textStyle(.overline).textCase(.uppercase)
    }
}

private struct SwitchTint: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content.tint(palette.switchOn)
    }
}
