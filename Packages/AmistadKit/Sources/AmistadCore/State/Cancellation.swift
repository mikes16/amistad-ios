import Foundation

/// Lo que lanza una petición cancelada: `CancellationError`, `URLError.cancelled` de `URLSession`, o cualquier error
/// si la tarea ya se canceló (el cliente de la API envuelve el de `URLSession` como `APIError.transport`, que se
/// leería como «Sin conexión»).
///
/// Una carga cancelada (la pantalla dejó de verse, otra búsqueda la reemplazó) no es un error y tampoco cuenta como
/// hecha: no cambia lo que se ve, y al volver se pide de nuevo.
public func isCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    if let url = error as? URLError, url.code == .cancelled { return true }
    return Task.isCancelled
}
