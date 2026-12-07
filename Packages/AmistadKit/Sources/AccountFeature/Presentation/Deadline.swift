import Foundation

/// Espera `operation` hasta `limit`. Si tarda más, devuelve `fallback` y la operación sigue sola, sin que
/// nadie la espere (su resultado se pierde).
///
/// La sesión lo usa para no dejar a las pantallas esperando al servicio de inicio de sesión ni al registro
/// del teléfono.
func withDeadline<T: Sendable>(
    _ limit: Duration,
    fallback: T,
    _ operation: @escaping @Sendable () async -> T
) async -> T {
    await withCheckedContinuation { continuation in
        let once = ResumeOnce(continuation)
        let timer = Task {
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            once.resume(with: fallback)
        }
        Task {
            let value = await operation()
            once.resume(with: value)
            timer.cancel()
        }
    }
}

/// Reanuda una continuación una sola vez, la primera que llegue.
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(with value: T) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
