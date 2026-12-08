import Foundation

/// La llave de idempotencia de una acción que no debe hacerse dos veces: registrarse, cancelar, pagar, vender en
/// taquilla o cobrar en puerta.
///
/// - La llave se crea cuando se manda la acción por primera vez.
/// - Si la llamada falla sin respuesta (sin conexión, la API no contestó, un error), la misma acción con
///   los mismos datos repite la llave: si la primera sí llegó, la API contesta lo mismo que entonces en lugar
///   de hacerlo otra vez.
/// - Una respuesta definitiva (lo hizo, o por qué no) gasta la llave: la siguiente acción lleva otra.
/// - Si los datos cambian (otras personas, otro total), también lleva otra: la API rechaza una llave
///   repetida con otros datos. Por eso, mientras un intento no tiene respuesta, quien la usa no deja cambiar los
///   datos (en taquilla: «No supimos si se cobró · Revisar»).
public struct RetryKey<Action: Equatable> {
    private var pending: (action: Action, key: UUID)?
    private let makeKey: () -> UUID

    public init(makeKey: @escaping () -> UUID) {
        self.makeKey = makeKey
    }

    /// La llave para mandar `action` ahora: la misma del intento anterior si fue esta acción y no tuvo
    /// respuesta; si no, una nueva.
    public mutating func key(for action: Action) -> UUID {
        if let pending, pending.action == action {
            return pending.key
        }
        let key = makeKey()
        pending = (action, key)
        return key
    }

    /// Llegó la respuesta de `action`: su llave ya no se repite.
    public mutating func answered(_ action: Action) {
        if pending?.action == action {
            pending = nil
        }
    }

    /// Hay un intento sin respuesta (su llave se repetiría).
    public var isPending: Bool { pending != nil }
}
