import Foundation

/// La notificación que se tocó, hasta que la raíz de la app la atiende.
///
/// Con la app cerrada, iOS entrega la notificación al arrancar, a veces antes de que la raíz se dibuje: lo que llega
/// antes se guarda y se entrega en cuanto la raíz empieza a escuchar (`listen`); lo que llega después, al llegar. Cada
/// una se entrega una sola vez. Si llegan dos antes de escuchar, cuenta la última (la que la persona tocó al final).
///
/// Aparte, lo que llega con la app abierta (`arrived`), sin que nadie lo toque: no abre nada, solo avisa a quien
/// escucha (`listenArrivals`) para que lo que se ve se ponga al día. No se guarda: lo que llega sin nadie escuchando
/// lo ve la app al volver al frente.
@MainActor
public final class NotificationInbox {
    private var pending: PushDestination?
    private var handler: (@MainActor (PushDestination) -> Void)?
    private var arrivals: (@MainActor (PushDestination) -> Void)?

    public init() {}

    /// La persona tocó una notificación.
    public func received(_ destination: PushDestination) {
        if let handler {
            handler(destination)
        } else {
            pending = destination
        }
    }

    /// La raíz empieza a escuchar: recibe lo que llegó antes y lo que llegue. Una raíz nueva reemplaza a la anterior.
    public func listen(_ handler: @escaping @MainActor (PushDestination) -> Void) {
        self.handler = handler
        if let waiting = pending {
            pending = nil
            handler(waiting)
        }
    }

    /// La raíz dejó de verse: lo que llegue espera a la siguiente.
    public func stopListening() {
        handler = nil
        arrivals = nil
    }

    /// Llegó una notificación con la app abierta (se muestra arriba; nadie la ha tocado).
    public func arrived(_ destination: PushDestination) {
        arrivals?(destination)
    }

    /// Quién se entera de lo que llega con la app abierta. Uno nuevo reemplaza al anterior.
    public func listenArrivals(_ handler: @escaping @MainActor (PushDestination) -> Void) {
        arrivals = handler
    }
}
