import Foundation

/// Lo que se le pide a un almacén, en orden: cada operación espera a la anterior, así un guardado que salió antes de
/// un borrado no puede quedar después. Cada una va en su propia tarea: cancelar a quien la pidió no la deja a medias.
@MainActor
final class InOrder {
    private var last: Task<Void, Never>?

    func run(_ operation: @escaping @Sendable () async -> Void) async {
        let previous = last
        let task = Task {
            await previous?.value
            await operation()
        }
        last = task
        await task.value
    }

    func value<Value: Sendable>(_ operation: @escaping @Sendable () async -> Value) async -> Value {
        let previous = last
        let task = Task {
            await previous?.value
            return await operation()
        }
        last = Task { _ = await task.value }
        return await task.value
    }
}
