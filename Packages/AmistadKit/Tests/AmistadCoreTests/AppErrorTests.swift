import Foundation
import Testing
@testable import AmistadCore

@Suite("Errores como los ve la app")
struct AppErrorTests {
    private struct Custom: AppErrorConvertible {
        var appError: AppError { AppError(.maintenance, code: "maintenance") }
    }

    private struct Unknown: Error {}

    @Test func convertsWhatItKnows() {
        #expect(AppError(AppError(.updateRequired)) == AppError(.updateRequired))
        #expect(AppError(Custom()) == AppError(.maintenance, code: "maintenance"))
        #expect(AppError(URLError(.notConnectedToInternet)).reason == .offline)
        #expect(AppError(Unknown()).reason == .failed)
    }

    @Test func eachReasonHasItsMessage() {
        #expect(AppError(.offline).message == "No hay conexión. Revisa tu internet e inténtalo de nuevo.")
        #expect(AppError(.unauthenticated).message == "Tu sesión terminó. Inicia sesión de nuevo.")
        #expect(AppError(.sessionUnverified).message == "No pudimos verificar tu sesión. Inténtalo de nuevo en un momento.")
        #expect(AppError(.maintenance).message == "Estamos haciendo ajustes. Vuelve en unos minutos.")
        #expect(AppError(.updateRequired).message == "Actualiza la app para continuar.")
        #expect(AppError(.failed).message == "No pudimos cargar esto. Inténtalo de nuevo.")
    }

    @Test func theCodesEveryScreenTreatsTheSameHaveTheirOwnText() {
        #expect(AppError(.failed, code: "rate_limited").message == "Demasiados intentos. Espera un momento.")
        #expect(AppError(.failed, code: "rate_limited", retryAfter: 1).message == "Demasiados intentos. Espera 1 segundo e inténtalo de nuevo.")
        #expect(AppError(.failed, code: "rate_limited", retryAfter: 90).message == "Demasiados intentos. Espera 2 minutos e inténtalo de nuevo.")
        #expect(AppError(.failed, code: "rate_limited", retryAfter: 60).message == "Demasiados intentos. Espera 1 minuto e inténtalo de nuevo.")
        #expect(AppError(.failed, code: "feature_disabled").message == "Esta función no está disponible por ahora.")
        #expect(AppError(.failed, code: "not_configured").message == "Esto todavía no está listo. Inténtalo más tarde.")
        #expect(AppError(.failed, code: "not_found").codeMessage == nil)
    }

    @Test func thePanelMessageWinsWhenThereIsOne() {
        #expect(AppError(.maintenance, serverMessage: "Volvemos a las 8").message == "Volvemos a las 8")
        #expect(AppError(.updateRequired, serverMessage: "  ").message == "Actualiza la app para continuar.")
        // Solo mantenimiento y versión obligatoria lo muestran.
        #expect(AppError(.failed, serverMessage: "x").message == "No pudimos cargar esto. Inténtalo de nuevo.")
    }

    @Test func theIconComesFromTheKindOfError() {
        #expect(AppError(.offline).symbol == "wifi.exclamationmark")
        let others: [AppError] = [
            AppError(.failed), AppError(.failed, code: "rate_limited"), AppError(.failed, code: "feature_disabled"),
            AppError(.maintenance), AppError(.updateRequired), AppError(.unauthenticated), AppError(.sessionUnverified),
        ]
        for error in others {
            #expect(error.symbol != "wifi.exclamationmark", "\(error)")
        }
        #expect(AppError(.offline).title == "Sin conexión")
        #expect(AppError(.failed).title == "No se pudo cargar")
        #expect(AppError(.failed, code: "rate_limited").title == "Demasiados intentos")
    }
}
