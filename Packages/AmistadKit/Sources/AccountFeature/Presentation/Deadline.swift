import Foundation

/// Espera `operation` hasta `limit`. Si tarda más, devuelve `fallback` y **cancela** la operación: la
/// cancelación es cooperativa, así que lo que la operación haga después de una pausa tiene que revisar
/// `Task.isCancelled` antes de seguir (las llamadas de red lo hacen solas). Su resultado se pierde.
///
/// La sesión lo usa para no dejar a las pantallas esperando al servicio de inicio de sesión ni al registro
/// del teléfono, y para que lo que se abandonó no actúe después sobre otra sesión.
///
/// - Parameter sleep: cómo se espera el tope; las pruebas ven que se suelta cuando gana la operación.
func withDeadline<T: Sendable>(
    _ limit: Duration,
    fallback: T,
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
    _ operation: @escaping @Sendable () async -> T
) async -> T {
    await withCheckedContinuation { continuation in
        let race = Race(continuation)
        let work = Task {
            let value = await operation()
            race.finish(with: value)
        }
        let timer = Task {
            try? await sleep(limit)
            guard !Task.isCancelled else { return }
            race.timeOut(with: fallback)
        }
        race.enter(work: work, timer: timer)
    }
}

/// La operación contra el tope: el primero que llega reanuda la continuación, una sola vez, y cancela al
/// otro. Si la operación pierde, se cancela; si gana, el tope deja de esperar.
private final class Race<T: Sendable>: @unchecked Sendable {
    private enum Winner {
        case work
        case timer
    }

    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var winner: Winner?
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    /// Las dos tareas ya existen. Si alguna llegó antes de que se anotaran, aquí se cancela a la otra.
    func enter(work: Task<Void, Never>, timer: Task<Void, Never>) {
        lock.lock()
        let decided = winner
        if decided == nil {
            self.work = work
            self.timer = timer
        }
        lock.unlock()
        switch decided {
        case .work?: timer.cancel()
        case .timer?: work.cancel()
        case nil: break
        }
    }

    func finish(with value: T) {
        settle(.work, value)
    }

    func timeOut(with fallback: T) {
        settle(.timer, fallback)
    }

    private func settle(_ who: Winner, _ value: T) {
        lock.lock()
        guard winner == nil, let continuation else {
            lock.unlock()
            return
        }
        winner = who
        self.continuation = nil
        let loser = who == .work ? timer : work
        work = nil
        timer = nil
        lock.unlock()
        loser?.cancel()
        continuation.resume(returning: value)
    }
}
