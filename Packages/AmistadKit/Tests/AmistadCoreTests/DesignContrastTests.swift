import Foundation
import Testing

/// El contraste de cada par texto/fondo que usan las apps, en los dos temas, con los colores de `Design/tokens.json`
/// (la fuente de `Tokens.generated.swift`): 4.5:1 para texto; 3:1 para texto grande, iconos y controles.
///
/// Un color con transparencia se mezcla sobre el fondo del tema, y el texto sobre esa mezcla.
@Suite("Diseño: contraste en los dos temas")
struct DesignContrastTests {
    private struct RGBA {
        let r, g, b, a: Double

        /// Este color encima de `base` (opaco).
        func over(_ base: RGBA) -> RGBA {
            RGBA(r: r * a + base.r * (1 - a), g: g * a + base.g * (1 - a), b: b * a + base.b * (1 - a), a: 1)
        }

        var luminance: Double {
            func channel(_ value: Double) -> Double {
                let c = value / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
        }
    }

    private struct Tokens {
        let themes: [String]
        let values: [String: Any]

        init() throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Design/tokens.json")
            let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let color = try #require(json["color"] as? [String: Any])
            themes = try #require(color["themes"] as? [[String: Any]]).compactMap { $0["id"] as? String }
            var values: [String: Any] = [:]
            for token in try #require(color["tokens"] as? [[String: Any]]) {
                if let name = token["name"] as? String { values[name] = token["value"] }
            }
            self.values = values
        }

        func color(_ name: String, _ theme: String, depth: Int = 0) throws -> RGBA {
            let raw = try #require(values[name], "No hay token \(name)")
            let text: String
            if let byTheme = raw as? [String: String] {
                text = try #require(byTheme[theme] ?? byTheme[themes[0]])
            } else {
                text = try #require(raw as? String)
            }
            if text.hasPrefix("{"), text.hasSuffix("}"), depth < 16 {
                return try color(String(text.dropFirst().dropLast()), theme, depth: depth + 1)
            }
            return try Self.parse(text)
        }

        static func parse(_ text: String) throws -> RGBA {
            if text.hasPrefix("#"), text.count == 7 {
                let hex = try #require(Int(text.dropFirst(), radix: 16))
                return RGBA(r: Double(hex >> 16 & 0xFF), g: Double(hex >> 8 & 0xFF), b: Double(hex & 0xFF), a: 1)
            }
            let numbers = text.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
                .split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            try #require(numbers.count >= 3, "Color no reconocido: \(text)")
            return RGBA(r: numbers[0], g: numbers[1], b: numbers[2], a: numbers.count > 3 ? numbers[3] : 1)
        }
    }

    private static func ratio(_ text: RGBA, on background: RGBA) -> Double {
        let ink = text.over(background)
        let (light, dark) = (max(ink.luminance, background.luminance), min(ink.luminance, background.luminance))
        return (light + 0.05) / (dark + 0.05)
    }

    /// Cada par que usan las apps: el texto (o el control) y los fondos sobre los que va.
    private static let pairs: [(text: String, backgrounds: [String], minimum: Double)] = [
        // El tinte de los controles del sistema: botones de texto, la pestaña elegida, botones de la barra.
        ("tint", ["bg", "surface"], 4.5),
        // Avisos y errores: los de un campo, «Borrar mi cuenta», las etiquetas de atención.
        ("warning-text", ["bg", "surface", "warning-tint"], 4.5),
        // Texto secundario.
        ("ink-muted", ["bg", "surface", "surface-tile"], 4.5),
        // Enlaces y el aviso informativo.
        ("brand-text", ["bg", "surface", "brand-tint"], 4.5),
        ("ink", ["bg", "surface", "surface-tile"], 4.5),
        // Los rellenos con texto encima.
        ("on-brand", ["brand"], 4.5),
        ("success-text", ["success-tint"], 4.5),
        // El contorno de los campos: un control.
        ("border-strong", ["bg", "surface"], 3),
        // La perilla del interruptor sobre su riel encendido: un control.
        ("on-brand", ["switch-on"], 3),
        // Los veredictos del escáner, a pantalla completa encima de la cámara.
        ("on-door-pass", ["door-pass"], 4.5),
        ("on-door-caution", ["door-caution"], 4.5),
        ("on-door-stop", ["door-stop"], 4.5),
        // Los botones y las casillas encima de un veredicto: rellenos con el color del texto y su letra con el del
        // fondo, o borde y casilla con el color del texto (`VerdictButtonStyle` en el escáner).
        ("door-pass", ["on-door-pass"], 4.5),
        ("door-caution", ["on-door-caution"], 4.5),
        ("door-stop", ["on-door-stop"], 4.5),
    ]

    /// Lo que va encima de algo que no es un color liso (la cámara) tiene que ser opaco: un fondo translúcido deja
    /// el texto sobre lo que haya detrás.
    private static let opaque = ["door-pass", "door-caution", "door-stop", "on-door-pass", "on-door-caution", "on-door-stop", "switch-on"]

    @Test func whatGoesOverTheCameraIsOpaqueInBothThemes() throws {
        let tokens = try Tokens()
        for theme in tokens.themes {
            for name in Self.opaque {
                #expect(try tokens.color(name, theme).a == 1, "\(theme): \(name) es translúcido")
            }
        }
    }

    @Test func everyTextReadsOnItsBackgroundsInBothThemes() throws {
        let tokens = try Tokens()
        #expect(tokens.themes == ["amistad", "servidores"])
        var failures: [String] = []
        for theme in tokens.themes {
            let screen = try tokens.color("bg", theme)
            for pair in Self.pairs {
                let text = try tokens.color(pair.text, theme)
                for name in pair.backgrounds {
                    let background = try tokens.color(name, theme).over(screen)
                    let ratio = Self.ratio(text, on: background)
                    if ratio < pair.minimum {
                        failures.append("\(theme): \(pair.text) sobre \(name) da \(String(format: "%.2f", ratio)):1 (mínimo \(pair.minimum):1)")
                    }
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test func theRatioIsTheOneOfTheGuidelines() throws {
        let black = try Tokens.parse("#000000")
        let white = try Tokens.parse("#ffffff")
        #expect(abs(Self.ratio(black, on: white) - 21) < 0.01)
        #expect(abs(Self.ratio(white, on: white) - 1) < 0.01)
        // El azul de marca sobre el fondo oscuro de Servidores: lo que se veía en los controles.
        let brand = try Tokens.parse("#233f8f")
        let dark = try Tokens.parse("#121110")
        #expect(Self.ratio(brand, on: dark) < 3)
    }
}
