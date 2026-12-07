import Foundation

/// Avisa que mis registros cambiaron desde la app: me registré a un evento o cancelé un registro.
///
/// Registrarse no cambia la sesión, así que su generación no sirve para saber que hay que recargar. Esto es
/// lo mismo para mis registros: la app arma uno solo y lo pasa por inicializador a quien los cambia (el
/// registro y la cancelación llaman `record()` al recibir la respuesta) y a quien los muestra (Inicio, «Mis
/// eventos», el detalle de un registro y la parte de registro de un evento). Quien los muestra:
///
/// - recarga cuando cambia `version`, igual que con la generación de la sesión
///   (`.task(id: model.reloadKey)`, con las dos);
/// - anota `version` al pedirlos y descarta una respuesta pedida antes de un cambio: ya viene lo nuevo y la
///   respuesta vieja no debe pisarlo.
///
/// Si la implementación es `@Observable` (la de la app lo es), leer `version` desde una vista la vuelve a
/// dibujar cuando cambia.
@MainActor
public protocol RegistrationChanges: AnyObject {
    /// Sube con cada cambio.
    var version: Int { get }
    /// Mis registros cambiaron: lo llama quien registró o canceló, con la respuesta ya en la mano.
    func record()
}
