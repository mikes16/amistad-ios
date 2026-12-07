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
}
