import AmistadCore
import Foundation

/// Una hoja de pago con tarjeta de mentiras, para vistas previas y pruebas: no abre nada y contesta lo que se le
/// diga. Anota con qué se abrió y cuántas veces se cerró desde fuera.
@MainActor
public final class PreviewCardSheet: CardPaymentSheet {
    public var isAvailable: Bool
    /// Lo que contesta cada vez que se abre, en orden; cuando se acaban, `canceled`.
    public var results: [CardSheetResult]
    public private(set) var presented: [String] = []
    public private(set) var dismissals = 0

    public init(isAvailable: Bool = true, results: [CardSheetResult] = [.completed]) {
        self.isAvailable = isAvailable
        self.results = results
    }

    public func present(clientSecret: String) async -> CardSheetResult {
        presented.append(clientSecret)
        return results.isEmpty ? .canceled : results.removeFirst()
    }

    public func dismiss() {
        dismissals += 1
    }
}
