import Foundation

/// Lo que una respuesta de la API dice de sus compuertas (mantenimiento y versión), con el orden en que salió su
/// petición. Lo arma el cliente de la API (`GraphQLClient(gateObserver:)`) y lo lee la compuerta de la app.
///
/// El orden importa: una respuesta que llega tarde (una petición que salió antes de que terminara el mantenimiento) no
/// debe pisar a otra más nueva que ya pasó.
public struct GateSignal: Hashable, Sendable {
    /// El error de las compuertas (`maintenance`, `update_required`), o `nil` si la respuesta pasó.
    public let error: AppError?
    /// El orden en que salió la petición: crece con cada una.
    public let sent: UInt64

    public init(error: AppError?, sent: UInt64) {
        self.error = error
        self.sent = sent
    }
}
