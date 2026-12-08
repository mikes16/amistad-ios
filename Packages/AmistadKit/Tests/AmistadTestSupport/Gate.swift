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
/// colgar la corrida), y de ahí en adelante `wait()` falla de inmediato y contestar sin petición no hace nada. Y una
/// petición que nadie contesta (una que la prueba no esperaba) falla con `Expired` pasado `answerLimit`, en lugar
/// de colgar la corrida.
public actor Gate<Value: Sendable> {
    /// La petición no llegó a tiempo, o nadie la contestó.
    public struct Expired: Error {}

    private var pending: [(id: Int, continuation: CheckedContinuation<Value, any Error>)] = []
    private var expired = false
    private var requests = 0
    private let answerLimit: Duration

    public init(answerLimit: Duration = .seconds(30)) {
        self.answerLimit = answerLimit
    }

    /// Lo llama el repositorio falso: espera a que la prueba conteste (hasta `answerLimit`).
    public func wait() async throws -> Value {
        if expired { throw Expired() }
        requests += 1
        let id = requests
        let limit = answerLimit
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            await self?.expire(id)
        }
        return try await withCheckedThrowingContinuation { pending.append((id, $0)) }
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
        pending.removeFirst().continuation.resume(returning: value)
    }

    /// Contesta la petición más nueva: para que una respuesta vieja llegue después de una nueva.
    public func answerNewest(_ value: Value) {
        guard !pending.isEmpty else { return }
        pending.removeLast().continuation.resume(returning: value)
    }

    /// Hace fallar la petición más vieja.
    public func fail(_ error: any Error) {
        guard !pending.isEmpty else { return }
        pending.removeFirst().continuation.resume(throwing: error)
    }

    /// Nadie contestó a tiempo esta petición.
    private func expire(_ id: Int) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending.remove(at: index).continuation.resume(throwing: Expired())
    }

    private static func fail(_ message: String) {
        #if canImport(Testing)
        Issue.record(Comment(rawValue: message))
        #else
        preconditionFailure(message)
        #endif
    }
}
