import Foundation
#if canImport(Testing)
import Testing
#endif

/// Una respuesta que la prueba suelta cuando quiere, para ver el estado de un view model mientras carga.
///
/// El repositorio falso de la prueba llama `wait()` y se queda esperando; la prueba espera con
/// `requested()` a que llegue la petición, revisa el estado y contesta con `answer(_:)` o `fail(_:)`.
///
/// Nada espera para siempre: si la petición no llega a tiempo, `requested()` hace fallar la prueba (en lugar de
/// colgar la corrida), y de ahí en adelante `wait()` falla de inmediato y contestar sin petición no hace nada.
public actor Gate<Value: Sendable> {
    /// La petición no llegó a tiempo.
    public struct Expired: Error {}

    private var pending: [CheckedContinuation<Value, any Error>] = []
    private var expired = false

    public init() {}

    /// Lo llama el repositorio falso: espera a que la prueba conteste.
    public func wait() async throws -> Value {
        if expired { throw Expired() }
        return try await withCheckedThrowingContinuation { pending.append($0) }
    }

    /// Espera a que haya `count` peticiones sin contestar (una, si no se dice), hasta `limit`. Si no llegan, la
    /// prueba falla.
    public func requested(
        _ count: Int = 1,
        within limit: Duration = .seconds(10),
        file: StaticString = #fileID,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + limit
        while pending.count < count {
            if ContinuousClock.now > deadline {
                expired = true
                Self.fail("La petición no llegó en \(limit) (\(file):\(line))")
                return
            }
            await Task.yield()
        }
    }

    /// Contesta la petición más vieja.
    public func answer(_ value: Value) {
        guard !pending.isEmpty else { return }
        pending.removeFirst().resume(returning: value)
    }

    /// Contesta la petición más nueva: para que una respuesta vieja llegue después de una nueva.
    public func answerNewest(_ value: Value) {
        guard !pending.isEmpty else { return }
        pending.removeLast().resume(returning: value)
    }

    /// Hace fallar la petición más vieja.
    public func fail(_ error: any Error) {
        guard !pending.isEmpty else { return }
        pending.removeFirst().resume(throwing: error)
    }

    private static func fail(_ message: String) {
        #if canImport(Testing)
        Issue.record(Comment(rawValue: message))
        #else
        preconditionFailure(message)
        #endif
    }
}
