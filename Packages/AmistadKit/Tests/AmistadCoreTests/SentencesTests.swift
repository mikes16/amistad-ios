import Testing
@testable import AmistadCore

/// Frases juntas con su puntuación: un mensaje del panel sin punto no se pega a la siguiente.
@Suite("Frases juntas")
struct SentencesTests {
    @Test func eachSentenceKeepsOrGetsItsPunctuation() {
        #expect(Sentences.join("Actualiza Servidores", "No se cobró nada.") == "Actualiza Servidores. No se cobró nada.")
        #expect(Sentences.join("¿Listo?", "Sí!", "Espera…", "Fin.") == "¿Listo? Sí! Espera… Fin.")
        #expect(Sentences.join(nil, "  ", " Sin espacios de más ") == "Sin espacios de más.")
        #expect(Sentences.join([]) == "")
    }
}
