import AmistadCore
import SwiftUI
import UIKit

// Los iconos propios de Amistad (`Design/Icons/`, ver su README). El tipo `AmistadIcon` vive en `AmistadCore` (sin
// SwiftUI: lo guardan el dominio y los view models) y lo genera `scripts/generate_icons.py` junto con el catálogo
// `Resources/Icons.xcassets`. Este es el único archivo que nombra los conjuntos del catálogo: las pantallas piden el
// icono por su caso (`IconImage(.events)`, `Label("Compartir", icon: .share)`).

/// Cuánto mide un icono. Por omisión sigue al texto de al lado, como un símbolo del sistema sigue a su letra.
///
/// Un símbolo del sistema dibuja su círculo a unas 1.18 veces el tamaño de su letra; el círculo guía del juego mide 20
/// de 24. Por eso un icono de 1.4 veces la letra ocupa aproximadamente lo mismo que el símbolo que reemplaza (el icono
/// es un cuadro; el símbolo era tan ancho como su dibujo).
public struct IconSize: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// 1.4 veces la letra del estilo de texto que lo rodea (`textStyle`), o de la del cuerpo si no hay.
        case text
        /// Un tamaño que crece con la letra del teléfono, como el estilo del sistema dado.
        case scaled(CGFloat, Font.TextStyle)
        /// Un tamaño fijo (en barras, que no crecen con la letra).
        case fixed(CGFloat)
    }

    let kind: Kind

    /// Veces la letra que mide el icono que ocupa lo mismo que un símbolo del sistema de esa letra.
    public static let textRatio: CGFloat = 1.4

    /// Sigue al texto de al lado (`textStyle`), o a la letra del cuerpo si no hay estilo alrededor.
    public static var text: IconSize { IconSize(kind: .text) }

    /// En lugar de un símbolo del sistema con `.font(.system(style))`: crece con la letra, como ese estilo.
    public static func system(_ style: Font.TextStyle) -> IconSize {
        IconSize(kind: .scaled((systemPoints(style) * textRatio).rounded(), style))
    }

    /// En lugar de un símbolo del sistema con `.font(.system(size:))`: fijo, como esa letra.
    public static func system(size points: CGFloat) -> IconSize {
        IconSize(kind: .fixed((points * textRatio).rounded()))
    }

    /// Un lado de `points` que crece con la letra del teléfono como `style`.
    public static func scaled(_ points: CGFloat, relativeTo style: Font.TextStyle) -> IconSize {
        IconSize(kind: .scaled(points, style))
    }

    /// Un lado fijo de `points`.
    public static func fixed(_ points: CGFloat) -> IconSize {
        IconSize(kind: .fixed(points))
    }

    /// Un botón de la barra superior: 26, lo que ocupaba el símbolo del sistema en ese botón (unos 22). La barra no
    /// crece con la letra.
    public static var toolbar: IconSize { .fixed(26) }

    /// El icono de un estado vacío o de error (`ContentUnavailableView`): 58, lo que ocupaba el símbolo (unos 48).
    public static var emptyState: IconSize { .scaled(58, relativeTo: .largeTitle) }

    /// El lado de un icono de la barra de pestañas: 30, con el círculo guía de 25 que pide Apple para una pestaña.
    static let tabSide: CGFloat = 30

    /// Dónde cae la línea base del icono, como fracción de su alto, para que en una fila alineada por la línea base su
    /// centro quede a media altura de las mayúsculas (como un símbolo del sistema).
    static let baseline: CGFloat = 0.75

    /// La letra de cada estilo del sistema en el tamaño de letra por omisión.
    private static func systemPoints(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline, .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        default: return 17
        }
    }
}

/// Un icono del juego propio, del color de quien lo usa (`foregroundStyle`).
///
/// - `filled`: el relleno (elegido o estado). Un icono sin relleno (`menu`, las flechas…) usa su contorno.
/// - `size`: por omisión sigue al texto de al lado (`IconSize.text`).
/// - `label`: decorativo por omisión. Cuando el icono va solo y su botón no dice qué hace, la etiqueta para VoiceOver.
public struct IconImage: View {
    @Environment(\.iconTextSize) private var textSize
    /// La letra del cuerpo, que crece con la del teléfono: la del sistema cuando no hay un estilo de texto alrededor.
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @ScaledMetric private var scaledSide: CGFloat
    private let icon: AmistadIcon
    private let filled: Bool
    private let size: IconSize
    private let label: String?

    public init(_ icon: AmistadIcon, filled: Bool = false, size: IconSize = .text, label: String? = nil) {
        self.icon = icon
        self.filled = filled
        self.size = size
        self.label = label
        if case .scaled(let points, let style) = size.kind {
            _scaledSide = ScaledMetric(wrappedValue: points, relativeTo: style)
        } else {
            _scaledSide = ScaledMetric(wrappedValue: 0, relativeTo: .body)
        }
    }

    public var body: some View {
        image
            .renderingMode(.template)
            .resizable()
            .frame(width: side, height: side)
            .alignmentGuide(.firstTextBaseline) { $0.height * IconSize.baseline }
            .alignmentGuide(.lastTextBaseline) { $0.height * IconSize.baseline }
    }

    private var side: CGFloat {
        switch size.kind {
        case .text: return ((textSize ?? bodySize) * IconSize.textRatio).rounded()
        case .scaled: return scaledSide
        case .fixed(let points): return points
        }
    }

    private var image: Image {
        let name = icon.catalogName(filled: filled)
        if let label {
            return Image(name, bundle: .module, label: Text(label))
        }
        return Image(decorative: name, bundle: .module)
    }
}

public extension Image {
    /// El icono de una pestaña de la barra inferior: contorno sin elegir, relleno elegida (`menu` no tiene relleno:
    /// elegida usa el mismo dibujo y la distingue el tinte).
    ///
    /// `.tabItem` no respeta `.frame` ni `.resizable`: toma la imagen a su tamaño. Por eso aquí ya va dibujada a 30 pt
    /// (`IconSize.tabSide`), como plantilla para que la barra le ponga su tinte. Se dibuja una vez por conjunto y se
    /// guarda (`TabImages`): la raíz de cada app la pide en cada cambio de pestaña.
    @MainActor
    static func tab(_ icon: AmistadIcon, selected: Bool) -> Image {
        let name = icon.catalogName(filled: selected)
        if let image = TabImages.drawn[name] {
            return image
        }
        let image: Image
        if let vector = UIImage(named: name, in: .module, with: nil) {
            let side = IconSize.tabSide
            let drawn = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
                vector.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            }
            image = Image(uiImage: drawn.withRenderingMode(.alwaysTemplate))
        } else {
            image = Image(decorative: name, bundle: .module)
        }
        TabImages.drawn[name] = image
        return image
    }
}

/// Las imágenes de las pestañas ya dibujadas, por conjunto del catálogo (contorno o relleno).
@MainActor
private enum TabImages {
    static var drawn: [String: Image] = [:]
}

public extension Label where Title == Text, Icon == IconImage {
    /// Un texto con un icono del juego. El icono sigue al texto (`textStyle`) y toma su color, como lo hacía
    /// `Label(_:systemImage:)`.
    init(_ titleKey: LocalizedStringKey, icon: AmistadIcon, filled: Bool = false, size: IconSize = .text) {
        self.init {
            Text(titleKey)
        } icon: {
            IconImage(icon, filled: filled, size: size)
        }
    }

    /// Lo mismo, con un texto que ya viene armado (sin pasar por la traducción).
    @_disfavoredOverload
    init<S: StringProtocol>(_ title: S, icon: AmistadIcon, filled: Bool = false, size: IconSize = .text) {
        self.init {
            Text(title)
        } icon: {
            IconImage(icon, filled: filled, size: size)
        }
    }
}

extension AmistadIcon {
    /// El conjunto del catálogo: el relleno si se pide y existe; si no, el contorno.
    func catalogName(filled: Bool) -> String {
        filled ? (filledAssetName ?? assetName) : assetName
    }
}

// MARK: - El texto de al lado

private struct IconTextSizeKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// La letra del estilo de texto que rodea a un icono (ya con el tamaño de letra del teléfono). La pone
    /// `textStyle(_:)`; `IconImage` la sigue como un símbolo del sistema sigue a su letra.
    var iconTextSize: CGFloat? {
        get { self[IconTextSizeKey.self] }
        set { self[IconTextSizeKey.self] = newValue }
    }
}
