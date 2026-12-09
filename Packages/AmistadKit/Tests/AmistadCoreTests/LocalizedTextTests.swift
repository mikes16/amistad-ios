import AmistadCore
import Foundation
import Testing

/// Esta versión es en español: la interfaz y el contenido. El idioma del teléfono no cambia lo que se lee (en un
/// iPhone en inglés salían títulos en inglés dentro de pantallas en español).
@Suite("Textos en dos idiomas")
struct LocalizedTextTests {
    @Test func theContentIsInSpanishWhateverThePhoneSays() {
        #expect(LocalizedText(es: "Retiro de jóvenes", en: "Youth retreat").localized == "Retiro de jóvenes")
        #expect(LocalizedText(es: "Retiro de jóvenes").localized == "Retiro de jóvenes")
    }

    @Test func englishOnlyWhenSpanishIsMissing() {
        #expect(LocalizedText(es: "", en: "Youth retreat").localized == "Youth retreat")
        #expect(LocalizedText(es: "  ", en: "Youth retreat").localized == "Youth retreat")
        #expect(LocalizedText(es: "", en: nil).localized == "")
    }
}
