import Foundation

/// Una respuesta que la prueba suelta cuando quiere, para ver el estado de un view model mientras carga.
///
/// El repositorio falso de la prueba llama `wait()` y se queda esperando; la prueba espera con
/// `requested()` a que llegue la petición, revisa el estado y contesta con `answer(_:)` o `fail(_:)`.
public actor Gate<Value: Sendable> {
    private var pending: [CheckedContinuation<Value, any Error>] = []

    public init() {}

    /// Lo llama el repositorio falso: espera a que la prueba conteste.
    public func wait() async throws -> Value {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }

    /// Espera a que haya una petición sin contestar.
    public func requested() async {
        while pending.isEmpty {
            await Task.yield()
        }
    }

    /// Contesta la petición más vieja.
    public func answer(_ value: Value) {
        pending.removeFirst().resume(returning: value)
    }

    /// Hace fallar la petición más vieja.
    public func fail(_ error: any Error) {
        pending.removeFirst().resume(throwing: error)
    }
}
