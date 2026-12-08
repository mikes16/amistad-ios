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
///
/// `requested()` se suspende hasta que `wait()` la despierta; no pregunta en un ciclo. Un ciclo con `Task.yield()`
/// ocupaba el actor sin parar: donde las tareas tienen prioridad (en Apple), la prueba, si corría con más prioridad
/// que la tarea que tenía que llegar a `wait()`, podía no dejarla entrar al actor hasta que se le acababa el tiempo.
///
/// El tope de `requested()` es de 30 s: es el de una falla, no una espera (una prueba que pasa no tarda más). En el
/// simulador de la compilación automática, con mil pruebas en paralelo en un runner lento, 10 s llegaron a no
/// alcanzar. El de una petición sin contestar (60 s) queda por encima.
///
/// Una espera que vence dice qué sí llegó (cuántas peticiones, cuántas sin contestar, cuántas contestadas y desde
/// cuándo existe la compuerta). Y si después llega la petición, se anota cuánto tardó: así una falla dice si algo se
/// perdió (un defecto) o solo tardó más que el tope (una máquina ocupada).
public actor Gate<Value: Sendable> {
    /// La petición no llegó a tiempo, o nadie la contestó.
    public struct Expired: Error {}

    private var pending: [(id: Int, continuation: CheckedContinuation<Value, any Error>)] = []
    /// Quien espera en `requested()` a que haya `count` peticiones: se le contesta `true` al llegar, `false` si se
    /// le acabó el tiempo.
    private var watchers: [(id: Int, count: Int, continuation: CheckedContinuation<Bool, Never>)] = []
    private var watches = 0
    /// La espera que venció: desde cuándo y dónde. De ahí en adelante `wait()` falla de inmediato.
    private var missed: (since: ContinuousClock.Instant, file: StaticString, line: UInt)?
    private var requests = 0
    private var answered = 0
    private let created = ContinuousClock.now
    private let answerLimit: Duration

    public init(answerLimit: Duration = .seconds(60)) {
        self.answerLimit = answerLimit
    }

    /// Lo llama el repositorio falso: espera a que la prueba conteste (hasta `answerLimit`).
    public func wait() async throws -> Value {
        if let missed {
            Self.fail(
                "La petición llegó tarde: \(ContinuousClock.now - missed.since) después de empezar a esperarla "
                    + "(\(missed.file):\(missed.line)). No se perdió: tardó más que el tope."
            )
            throw Expired()
        }
        requests += 1
        let id = requests
        let limit = answerLimit
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            await self?.expire(id)
        }
        return try await withCheckedThrowingContinuation {
            pending.append((id, $0))
            wakeWatchers()
        }
    }

    /// Espera a que haya `count` peticiones sin contestar (una, si no se dice), hasta `limit`. Si no llegan, la
    /// prueba falla.
    public func requested(
        _ count: Int = 1,
        within limit: Duration = .seconds(30),
        file: StaticString = #fileID,
        line: UInt = #line
    ) async {
        guard pending.count < count else { return }
        let started = ContinuousClock.now
        watches += 1
        let id = watches
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            await self?.stopWatching(id)
        }
        let arrived = await withCheckedContinuation { watchers.append((id, count, $0)) }
        if !arrived {
            missed = (started, file, line)
            Self.fail(
                "La petición no llegó en \(limit) (\(file):\(line)): se esperaban \(count) sin contestar y había "
                    + "\(pending.count); llegaron \(requests) desde que se creó la compuerta, hace "
                    + "\(ContinuousClock.now - created), y se contestaron \(answered)."
            )
        }
    }

    /// Contesta la petición más vieja.
    public func answer(_ value: Value) {
        guard !pending.isEmpty else { return }
        answered += 1
        pending.removeFirst().continuation.resume(returning: value)
    }

    /// Contesta la petición más nueva: para que una respuesta vieja llegue después de una nueva.
    public func answerNewest(_ value: Value) {
        guard !pending.isEmpty else { return }
        answered += 1
        pending.removeLast().continuation.resume(returning: value)
    }

    /// Hace fallar la petición más vieja.
    public func fail(_ error: any Error) {
        guard !pending.isEmpty else { return }
        answered += 1
        pending.removeFirst().continuation.resume(throwing: error)
    }

    /// Llegó una petición: despierta a quien ya tiene las que esperaba.
    private func wakeWatchers() {
        let ready = watchers.filter { pending.count >= $0.count }
        watchers.removeAll { pending.count >= $0.count }
        for watcher in ready {
            watcher.continuation.resume(returning: true)
        }
    }

    /// Se le acabó el tiempo a quien esperaba en `requested()`, si sigue esperando.
    private func stopWatching(_ id: Int) {
        guard let index = watchers.firstIndex(where: { $0.id == id }) else { return }
        watchers.remove(at: index).continuation.resume(returning: false)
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
