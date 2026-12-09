/// Una acción que se fija después de crear a quien la llama: el contenedor arma la compuerta antes que las pantallas
/// que vuelven a cargar al destaparse.
@MainActor
final class Relay {
    var action: @MainActor () -> Void = {}

    func run() {
        action()
    }
}
