import AmistadCore
import Foundation
import Testing
@testable import StaffFeature

/// Los códigos que se tratan igual en toda la app tienen su texto también en Servidores.
@Suite("Servidores: los textos de los códigos de siempre")
struct StaffCodeTextsTests {
    @Test func rateLimitedFeatureDisabledAndNotConfiguredHaveTheirOwnText() {
        #expect(StaffText.failure(AppError(.failed, code: "rate_limited", retryAfter: 20), doing: "cobrar")
            == "Demasiados intentos. Espera 20 segundos e inténtalo de nuevo.")
        #expect(StaffText.failure(AppError(.failed, code: "feature_disabled"), doing: "cobrar") == "Esta función no está disponible por ahora.")
        #expect(StaffText.failure(AppError(.failed, code: "not_configured"), doing: "cobrar") == "Esto todavía no está listo. Inténtalo más tarde.")
        #expect(StaffText.failure(AppError(.failed, code: "internal_error"), doing: "cobrar") == "No pudimos cobrar. Inténtalo de nuevo.")
        #expect(StaffText.failure(AppError(.maintenance, serverMessage: "Volvemos a las 8"), doing: "cobrar") == "Volvemos a las 8")
    }
}
