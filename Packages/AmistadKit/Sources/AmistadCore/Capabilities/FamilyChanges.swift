import Foundation

/// Avisa que mi familia cambió desde la app: se agregó, se editó o se quitó a alguien, o entré o salí de una
/// familia.
///
/// Como `RegistrationChanges`, pero para la familia: la app arma uno solo y lo pasa por inicializador a quien la
/// cambia (llama `record()` con la respuesta en la mano) y a quien la muestra («Mi familia», la barra de registro de
/// un evento). Quien la muestra recarga cuando cambia `version` (`.task(id: model.reloadKey)`) y descarta una
/// respuesta pedida antes de un cambio.
///
/// Unirse a una familia o salir de una cambia además de quién son los registros y los boletos: quien lo hace avisa
/// también a `RegistrationChanges`, para que mis registros, mis boletos y lo guardado sin señal se vuelvan a pedir.
@MainActor
public protocol FamilyChanges: AnyObject {
    /// Sube con cada cambio.
    var version: Int { get }
    /// Mi familia cambió: lo llama quien la cambió, con la respuesta ya en la mano.
    func record()
}
