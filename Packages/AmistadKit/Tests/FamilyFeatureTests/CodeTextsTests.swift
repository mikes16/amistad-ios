import AmistadCore
import Foundation
import Testing
@testable import FamilyFeature

/// Los códigos que se tratan igual en toda la app tienen su texto también en Familia.
@Suite("Familia: los textos de los códigos de siempre")
struct FamilyCodeTextsTests {
    @Test func rateLimitedAndNotConfiguredHaveTheirOwnText() {
        #expect(FamilyText.failure(AppError(.failed, code: "rate_limited"), doing: "invitar") == "Demasiados intentos. Espera un momento.")
        #expect(FamilyText.failure(AppError(.failed, code: "not_configured"), doing: "invitar") == "Esto todavía no está listo. Inténtalo más tarde.")
        #expect(FamilyText.failure(AppError(.failed, code: "not_found"), doing: "invitar") == "No pudimos invitar. Inténtalo de nuevo.")
    }
}
